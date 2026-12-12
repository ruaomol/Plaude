import SwiftUI
import PiKit

struct EffortPickerAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}

/// The current ideal height is measured during placement, including backend errors.
struct EffortPickerLayer: View {
    @EnvironmentObject var store: AppStore
    let anchor: Anchor<CGRect>
    @FocusState private var keyboardFocus: Bool
    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { store.showEffortPicker = false }
                AnchoredPopoverSurface(anchor: geometry[anchor], width: 268, radius: 12) { ReasoningMenu() }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        }.focusable().focused($keyboardFocus).onAppear { keyboardFocus = true }
            .onExitCommand { store.showEffortPicker = false }
    }
}

struct ReasoningMenu: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var preview = 3.0
    @ViewState private var editing = false
    @ViewState private var saving = false
    @ViewState private var requested: Int?

    private var locale: String { store.interfaceLocale }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    private var peakTheme: EffortPeakTheme {
        store.mode == .code ? EffortPeakTheme(provider: store.codeProvider) : .plaude
    }
    private var levels: [String] { store.reasoningLevels.isEmpty ? [store.reasoning?.level ?? "none"] : store.reasoningLevels }
    private var selected: Int { Int(min(Double(levels.count - 1), max(0, preview.rounded()))) }
    private var selectedLevel: String { levels[selected] }
    private var isPeak: Bool { selected == levels.count - 1 && ["xhigh", "max", "ultra"].contains(selectedLevel) }
    private var interactive: Bool { levels.count > 1 && store.reasoning != nil && (!store.isLoading || saving) }
    private var detail: String {
        let map: [String: String] = [
            "none": "关闭额外推理",
            "minimal": "尽量减少思考开销",
            "low": "偏向更快的响应",
            "medium": "平衡速度与推理深度",
            "high": "为复杂任务多想一步",
            "xhigh": "投入更多推理",
            "max": "尽可能深入地思考",
            "ultra": "使用最高思考强度"
        ]
        return ui(map[selectedLevel] ?? effortName(selectedLevel))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 6) {
                CDSIcon(symbol: "ExtendedThinking", size: 14)
                    .foregroundStyle(isPeak ? peakTheme.accentColor : Theme.secondary)
                Text(ui("思考强度"))
                    .font(Theme.sans(12.5, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Spacer(minLength: 4)
                if saving || store.isLoading || store.reasoningLevels.isEmpty && store.reasoningError == nil {
                    ProviderLoadingView(
                        kind: store.mode == .code ? (store.codeProvider == .codex ? .codex : store.codeProvider == .antigravity ? .antigravity : .pi) : .pi,
                        label: "正在保存思考强度",
                        size: 14,
                        delay: 0
                    )
                } else {
                    Text(ui(effortName(selectedLevel)))
                        .font(Theme.sans(12, weight: isPeak ? .semibold : .medium))
                        .foregroundStyle(isPeak ? peakTheme.accentColor : Theme.text)
                        .contentTransition(.opacity)
                }
            }
            .frame(height: 20)
            .animation(reduceMotion ? nil : AppMotion.state, value: selectedLevel)

            if levels.count > 1 {
                VStack(spacing: 0) {
                    HStack {
                        Text(ui("更快"))
                        Spacer()
                        Text(ui("更深入"))
                    }
                    .font(Theme.sans(11))
                    .foregroundStyle(Theme.quiet)

                    EffortSlider(
                        value: $preview,
                        enabled: interactive,
                        maximumIndex: max(1, levels.count - 1),
                        levels: levels,
                        theme: peakTheme,
                        onEditing: { editing = $0 },
                        onCommit: commit
                    )
                    .padding(.top, 2)
                }

                // Direct one-click level chips for instant, unambiguous selection.
                HStack(spacing: 3) {
                    ForEach(Array(levels.enumerated()), id: \.element) { index, level in
                        let active = index == selected
                        let peakChip = index == levels.count - 1 && ["xhigh", "max", "ultra"].contains(level)
                        Button {
                            guard interactive else { return }
                            withAnimation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.78)) {
                                preview = Double(index)
                            }
                            commit(index)
                        } label: {
                            Text(ui(levels.count > 5 ? compactEffortName(level) : effortName(level)))
                                .font(Theme.sans(11, weight: active ? .medium : .regular))
                                .foregroundStyle(active ? (peakChip ? peakTheme.accentColor : Theme.text) : Theme.quiet)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .frame(height: 24)
                                .background(
                                    active ? Theme.surface : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(active ? (peakChip ? peakTheme.glowColor.opacity(0.45) : Theme.border.opacity(0.75)) : Color.clear, lineWidth: 0.6)
                                )
                        }
                        .buttonStyle(.plain)
                        .disabled(!interactive)
                    }
                }
                .padding(2)
                .background(Theme.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let error = store.reasoningError {
                VStack(alignment: .leading, spacing: 6) {
                    Text(error).foregroundStyle(Theme.clay).font(Theme.sans(11)).lineLimit(3)
                    Button(ui("重新读取")) { Task { await store.prepareEffortPicker() } }
                        .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 6))
                        .font(Theme.sans(11.5))
                        .disabled(store.isLoading)
                }
            } else {
                Text(store.reasoning == nil ? "" : detail)
                    .font(Theme.sans(11.5))
                    .foregroundStyle(Theme.quiet)
                    .contentTransition(.opacity)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 16)
                    .animation(reduceMotion ? nil : AppMotion.state, value: selectedLevel)
            }
        }
        .padding(12)
        .onAppear { synchronize() }
        .onChange(of: store.reasoning) { _, _ in if !editing && !saving { synchronize() } }
        .onChange(of: levels) { _, _ in if !editing && !saving { synchronize() } }
    }

    private func commit(_ index: Int) {
        guard levels.indices.contains(index) else { return }
        if !saving, store.reasoning?.level == levels[index] { return }
        requested = index
        guard !saving else { return }
        saving = true
        Task { @MainActor in
            // Keep only the latest settled choice while an earlier confirmation is in flight.
            while let next = requested {
                requested = nil
                guard levels.indices.contains(next) else { continue }
                await store.selectReasoning(levels[next])
            }
            saving = false
            if !editing { synchronize() }
        }
    }

    private func synchronize() {
        if let level = store.reasoning?.level, let index = levels.firstIndex(of: level) {
            preview = Double(index)
        } else if !levels.isEmpty {
            preview = Double(min(levels.count - 1, max(0, Int(preview.rounded()))))
        }
    }
}

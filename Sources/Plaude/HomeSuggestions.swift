import SwiftUI
import AppKit
import PiKit


struct HomeSuggestionSelection {
    let category: PromptCategory
    let prompts: [String]
    var preferredHeight: CGFloat { 50 + CGFloat(prompts.count) * 42 }
}

struct HomeSuggestions: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.plaudeWindowSize) private var windowSize
    @ViewState private var pools = Dictionary(uniqueKeysWithValues: PromptCategory.allCases.map { ($0, Array($0.candidates(locale: InterfaceLanguage.current).shuffled().prefix(5))) })
    @ViewState private var initialRevealDone = false

    private var morphAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.30, dampingFraction: 0.88)
    }

    var body: some View {
        ZStack(alignment: .top) {
            if let selection = store.homeSuggestion {
                HomeSuggestionPanel(selection: selection)
                    .frame(height: SuggestionPanelLayout.height(preferred: selection.preferredHeight, viewport: windowSize.height - 46))
                    .id(selection.category)
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.982, anchor: .top)).combined(with: .offset(y: -5)),
                        removal: .opacity.combined(with: .scale(scale: 0.985, anchor: .top)).combined(with: .offset(y: -3))
                    ))
            } else {
                WrappingChips(spacing: 8) {
                    ForEach(Array(PromptCategory.allCases.enumerated()), id: \.element) { index, item in
                        Button {
                            store.showModelPicker = false; store.showEffortPicker = false
                            store.dismissSidebarPreview()
                            ClaudeUIAudio.shared.play(.panelOpen)
                            withAnimation(morphAnimation) {
                                store.homeSuggestion = HomeSuggestionSelection(category: item, prompts: pools[item] ?? [])
                            }
                        } label: {
                            HStack(spacing: 7) {
                                PromptCategoryIcon(category: item)
                                Text(item.title(locale: store.interfaceLocale))
                            }
                            .font(Theme.sans(13, weight: .regular))
                            .padding(.horizontal, 11)
                            .frame(height: 33)
                        }
                        .buttonStyle(PromptChipStyle())
                        .accessibilityLabel(item.title(locale: store.interfaceLocale))
                        .modifier(ChipEntrance(delay: initialRevealDone ? 0 : Double(index) * 0.04, enabled: !initialRevealDone))
                    }
                }
                .frame(maxWidth: .infinity)
                .disabled(store.isDictating)
                .transition(reduceMotion ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(y: 4)),
                    removal: .opacity.combined(with: .scale(scale: 0.985, anchor: .top))
                ))
            }
        }
        .animation(morphAnimation, value: store.homeSuggestion?.category)
        .onAppear {
            if !initialRevealDone {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { initialRevealDone = true }
            }
        }
        .onChange(of: store.interfaceLocale) { _, locale in
            pools = Dictionary(uniqueKeysWithValues: PromptCategory.allCases.map { ($0, Array($0.candidates(locale: locale).shuffled().prefix(5))) })
        }
        .onDisappear { store.homeSuggestion = nil; store.draftPreview = nil }
    }
}

/// Participates in the home layout: always unfolds below the composer.
/// The outer scroll view makes room; this inner viewport bounds long suggestions.
struct HomeSuggestionPanel: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    let selection: HomeSuggestionSelection
    @FocusState private var focused: Int?
    @ViewState private var hoveredIndex: Int?
    @ViewState private var rowsVisible = false

    private var activeIndex: Int? { hoveredIndex ?? focused }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
        let dark = colorScheme == .dark
        panel
            .background(Theme.surface, in: shape)
            .overlay(shape.stroke(Theme.border.opacity(dark ? 0.92 : 0.85), lineWidth: 0.6).allowsHitTesting(false))
            .shadow(color: .black.opacity(dark ? 0.16 : 0.032), radius: 5, y: 1.5)
            .onExitCommand { dismiss() }
            .onAppear {
                if reduceMotion { rowsVisible = true }
                else {
                    withAnimation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.22)) { rowsVisible = true }
                }
            }
    }

    private var panel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                CDSIcon(symbol: selection.category.icon, size: 15)
                    .foregroundStyle(Theme.secondary)
                Text(selection.category.title(locale: store.interfaceLocale))
                    .font(Theme.sans(12, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                Spacer()
                IconButton(icon: "X", label: InterfaceLanguage.text("关闭建议")) { dismiss() }
            }
            .padding(.leading, 10)
            .padding(.trailing, 2)
            .padding(.bottom, 4)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(Array(selection.prompts.enumerated()), id: \.offset) { index, prompt in
                            let isActive = activeIndex == index
                            let hideDividerBelow = activeIndex == index || activeIndex == index + 1
                            Button { select(prompt) } label: {
                                PromptRow(title: prompt, active: isActive, reduced: reduceMotion)
                            }
                            .buttonStyle(PromptOptionStyle(active: isActive))
                            .focused($focused, equals: index)
                            .id(index)
                            .opacity(rowsVisible || reduceMotion ? 1 : 0)
                            .offset(y: rowsVisible || reduceMotion ? 0 : 4)
                            .animation(
                                reduceMotion ? nil : .timingCurve(0.22, 0.75, 0.25, 1, duration: 0.20).delay(Double(index) * 0.022),
                                value: rowsVisible
                            )
                            .onHover { inside in
                                if inside {
                                    hoveredIndex = index
                                    store.draftPreview = prompt
                                } else if hoveredIndex == index {
                                    hoveredIndex = nil
                                    store.draftPreview = focused.map { selection.prompts[$0] }
                                }
                            }
                            if index < selection.prompts.count - 1 {
                                Rectangle()
                                    .fill(Theme.border.opacity(hideDividerBelow ? 0 : 0.55))
                                    .frame(height: 0.5)
                                    .padding(.horizontal, 10)
                                    .animation(reduceMotion ? nil : AppMotion.hover, value: hideDividerBelow)
                            }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .onChange(of: focused) { _, value in
                    if let index = value {
                        withAnimation(reduceMotion ? nil : AppMotion.hover) { proxy.scrollTo(index) }
                        store.draftPreview = selection.prompts[index]
                    }
                }
            }
        }
        .padding(8)
        .onMoveCommand { direction in
            guard !selection.prompts.isEmpty else { return }
            if direction == .down { focused = min((focused ?? -1) + 1, selection.prompts.count - 1) }
            else if direction == .up { focused = max((focused ?? 1) - 1, 0) }
        }
    }

    private func dismiss() {
        ClaudeUIAudio.shared.play(.panelClose)
        withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.90)) {
            store.homeSuggestion = nil
            store.draftPreview = nil
        }
    }

    private func select(_ prompt: String) {
        ClaudeUIAudio.shared.play(.softTap)
        store.homeSuggestion = nil
        store.draftPreview = nil
        store.draft = prompt
        if store.attachments.isEmpty { Task { await store.send() } }
    }
}

private struct PromptCategoryIcon: View {
    let category: PromptCategory
    @Environment(\.cdsIconHovered) private var hovered
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    private var tilt: Double {
        guard hovered && !reduceMotion else { return 0 }
        switch category { case .write: return -10; case .learn: return -8; case .life: return 8; default: return 0 }
    }
    var body: some View {
        HoverAnimatedIcon(symbol: category.icon, size: 17)
            .rotationEffect(.degrees(tilt))
            .offset(y: hovered && !reduceMotion && category == .learn ? -1.2 : 0)
            .scaleEffect(hovered && !reduceMotion ? 1.06 : 1)
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.72), value: hovered)
    }
}

struct ChipEntrance: ViewModifier {
    let delay: Double
    var enabled = true
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var shown = false
    func body(content: Content) -> some View {
        let visible = shown || reduceMotion || !enabled
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible ? 0 : 7)
            .onAppear {
                guard enabled, !reduceMotion else { shown = true; return }
                withAnimation(.timingCurve(0.22, 0.75, 0.25, 1, duration: 0.26).delay(delay)) { shown = true }
            }
    }
}

private struct PromptRow: View {
    let title: String
    let active: Bool
    let reduced: Bool
    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(Theme.sans(13.5))
                .foregroundStyle(active ? Theme.text : Theme.secondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            CDSIcon(symbol: "ArrowRight", size: 13)
                .foregroundStyle(Theme.secondary)
                .opacity(active ? 0.85 : 0)
                .offset(x: active || reduced ? 0 : -4)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .animation(reduced ? nil : AppMotion.hover, value: active)
    }
}

struct PromptChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverChip(content: configuration.label, pressed: configuration.isPressed)
    }
    private struct HoverChip<Content: View>: View {
        var content: Content
        var pressed: Bool
        @ViewState private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.plaudeReduceMotion) private var reduceMotion
        @Environment(\.colorScheme) private var colorScheme
        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 9.5, style: .continuous)
            let dark = colorScheme == .dark
            content
                .environment(\.cdsIconHovered, enabled && (hovered || pressed))
                .foregroundStyle(enabled && hovered ? Theme.text : Theme.secondary)
                .background {
                    shape.fill(Theme.surface)
                        .overlay(shape.fill(Theme.hover.opacity(enabled && pressed ? 0.9 : enabled && hovered ? 0.55 : 0)))
                }
                .overlay(shape.stroke(Theme.border.opacity(hovered ? (dark ? 1.0 : 0.95) : 0.78), lineWidth: 0.6))
                .shadow(color: .black.opacity(hovered && !dark ? 0.035 : 0.015), radius: hovered ? 3 : 1.5, y: 1)
                .offset(y: hovered && !pressed && enabled && !reduceMotion ? -0.5 : 0)
                .scaleEffect(pressed && enabled && !reduceMotion ? 0.975 : 1)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: hovered)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: pressed)
                .contentShape(shape)
                .onHover { hovered = $0 }
        }
    }
}

private struct PromptOptionStyle: ButtonStyle {
    let active: Bool
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        configuration.label
            .background {
                shape.fill(
                    configuration.isPressed
                        ? Theme.selected.opacity(0.65)
                        : active ? Theme.hover.opacity(0.85) : .clear
                )
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.992 : 1)
            .animation(reduceMotion ? nil : AppMotion.hover, value: active)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.09), value: configuration.isPressed)
            .contentShape(shape)
    }
}

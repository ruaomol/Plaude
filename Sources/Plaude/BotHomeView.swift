import SwiftUI
import PiKit

enum BotHomeStep: Hashable { case welcome, identity, task }

/// Measure both real forms in the same layout pass. The character never changes
/// identity, and an interrupted reveal continues from its current geometry.
private struct BotHomeLayout: Layout {
    let step: BotHomeStep
    let reduced: Bool
    var reveal: CGFloat
    var task: CGFloat
    init(step: BotHomeStep, reduced: Bool) {
        self.step = step; self.reduced = reduced
        reveal = step == .welcome ? 0 : 1; task = step == .task ? 1 : 0
    }
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(reveal, task) }
        set { reveal = newValue.first; task = newValue.second }
    }
    private func sizes(_ proposal: ProposedViewSize, _ views: Subviews) -> [CGSize] {
        let width = max(0, proposal.width ?? 640)
        return views.enumerated().map { index, view in
            view.sizeThatFits(index == 0 ? .unspecified : .init(width: index == 1 ? width : min(340, width), height: nil))
        }
    }
    private var expansion: CGFloat { reduced ? (step == .welcome ? 0 : 1) : min(1, max(0, reveal)) }
    private var progress: CGFloat { reduced ? (step == .task ? 1 : 0) : min(1, max(0, task)) }
    private let gap: CGFloat = 20
    private func height(_ sizes: [CGSize]) -> CGFloat {
        sizes[0].height + gap + sizes[1].height * (1 - expansion) + expansion * (sizes[2].height * (1 - progress) + sizes[3].height * progress)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        .init(width: max(0, proposal.width ?? 640), height: max(proposal.height ?? 0, height(sizes(proposal, subviews))))
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = sizes(.init(width: bounds.width, height: nil), subviews)
        let top = bounds.midY - height(sizes) / 2
        subviews[0].place(at: .init(x: bounds.midX, y: top), anchor: .top, proposal: .init(sizes[0]))
        let formTop = top + sizes[0].height + gap
        for index in 1...3 {
            subviews[index].place(at: .init(x: bounds.midX, y: formTop), anchor: .top, proposal: .init(width: sizes[index].width, height: sizes[index].height))
        }
    }
}
private struct BotHomeStepInteraction: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let step: BotHomeStep
    private var active: Bool { store.botHomeVisible && store.botHomeStep == step }
    func body(content: Content) -> some View {
        content.disabled(!active).allowsHitTesting(active).accessibilityHidden(!active)
    }
}
/// Let the outgoing words clear before the incoming form becomes legible. Both
/// values are animatable, so reversing mid-flight never queues a second reveal.
private struct BotHomeReveal: AnimatableModifier {
    var visibility: CGFloat
    var offset: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(visibility, offset) }
        set { visibility = newValue.first; offset = newValue.second }
    }
    func body(content: Content) -> some View {
        content.opacity(min(1, max(0, visibility * 2 - 1))).offset(y: offset)
    }
}

struct BotSetupDraft {
    var name = "Plaude"
    var role = ""
    var artifactDraftInsertion: ArtifactDraftInsertion?
    var goal = "" { didSet { artifactDraftInsertion = artifactDraftInsertion?.followingEdit(from: oldValue, to: goal) } }
    var shape = "none"
    var color = "clay"
    var files: [Attachment] = []
}

/// A compact work entry using the existing composer and real teammates. The
/// character and creation forms remain mounted while the same draft unfolds.
struct BotHomeView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @FocusState private var focus: Field?
    @ViewState private var forward = true
    @ViewState private var primaryHovered = false
    @ViewState private var inputHovered = false
    @ViewState private var inputFocused = false
    @ViewState private var taskFocused = false
    @ViewState private var taskFocusRevision = 0
    private enum Field { case name, role }
    private var step: BotHomeStep { store.botHomeStep }
    private var busy: Bool { store.botWorking || store.botSetupOpening }
    private var locked: Bool { busy || store.botSetupCreatedID != nil }
    private var motion: Animation? { reduced ? nil : BotMotion.layout }
    private var attention: CGPoint {
        if reduced { return .zero }
        if focus != nil || taskFocused || (inputHovered || inputFocused) && step == .welcome { return CGPoint(x: 0, y: 0.58) }
        if primaryHovered { return CGPoint(x: 0.4, y: 0.5) }
        return .zero
    }
    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                BotHomeLayout(step: step, reduced: reduced) {
                    character(size: 142)
                    VStack(spacing: 24) {
                        Text(store.botHomeGreeting).font(Theme.serif(27)).multilineTextAlignment(.center).lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                        BotHomeComposer(focused: $inputFocused).onHover { inputHovered = $0 }
                        BotHomeSuggestions()
                    }
                        .modifier(BotHomeReveal(visibility: step == .welcome ? 1 : 0, offset: reduced || step == .welcome ? 0 : -5))
                        .animation(reduced ? nil : BotMotion.state, value: step)
                        .modifier(BotHomeStepInteraction(step: .welcome))
                    panel(.identity) { identity }
                    panel(.task) { firstTask }
                }.frame(maxWidth: 640, minHeight: max(0, geometry.size.height - 48))
                    .padding(.horizontal, 24).padding(.vertical, 24)
                    .frame(maxWidth: .infinity)
            }.scrollIndicators(.hidden)
        }.background(Theme.canvas)
            .animation(motion, value: step)
            .transaction { if reduced { $0.animation = nil; $0.disablesAnimations = true } }
            .onAppear { store.prepareBotHome() }
            .onChange(of: store.profile) { _, _ in store.prepareBotHome() }
            .onChange(of: store.activeCoworkers.isEmpty) { _, _ in store.refreshBotHomeGreeting() }
            .onChange(of: step) { _, value in
                primaryHovered = false
                focus = !locked && store.botHomeVisible && value == .identity ? .name : nil
                if !locked && store.botHomeVisible && value == .task { taskFocusRevision += 1 }
            }
            .onChange(of: store.botHomeVisible) { _, visible in
                if !visible { focus = nil; taskFocused = false; store.botSetupShowsAppearance = false }
            }
    }
    private func character(size: CGFloat) -> some View {
        let owner = store.profile, current = step
        return BotAppearanceButton(shape: $store.botSetup.shape, presented: $store.botSetupShowsAppearance,
            size: size, state: store.botCreationName != nil ? "spawning" : "idle", ambient: step == .welcome && store.botHomeVisible,
            enabled: !locked && store.botHomeVisible,
            label: step == .welcome ? "设置 Bot" : "更换形象", attention: attention,
            context: owner + "|" + String(describing: current),
            isActive: { store.profile == owner && store.botHomeVisible && store.botHomeStep == current },
            onPresent: { focus = nil },
            onActivate: step == .welcome ? { forward = true; store.beginBotSetup() } : nil)
            .keyboardShortcut(step == .welcome && store.botHomeVisible && !inputFocused && store.botSetup.goal.isEmpty && store.botSetup.files.isEmpty ? KeyboardShortcut(.return, modifiers: []) : nil)
            .accessibilityIdentifier("bot-home-appearance")
    }
    private func go(from source: BotHomeStep, to next: BotHomeStep) {
        guard store.botHomeVisible, step == source, !busy else { return }
        forward = next != .welcome && !(source == .task && next == .identity)
        store.playInterfaceCue(.workspaceTab)
        store.botHomeStep = next
    }
    private func panel<Content: View>(_ captured: BotHomeStep, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 22) { content(); actions(for: captured) }
            .fixedSize(horizontal: false, vertical: true)
            .modifier(BotHomeReveal(visibility: step == captured ? 1 : 0, offset: reduced || step == captured ? 0 : forward ? -5 : 5))
            .animation(reduced ? nil : BotMotion.state, value: step)
            .modifier(BotHomeStepInteraction(step: captured))
    }
    private var identity: some View {
        VStack(spacing: 14) {
            TextField("名字", text: $store.botSetup.name).font(Theme.sans(18, weight: .medium)).focused($focus, equals: .name)
                .frame(height: 26)
                .onSubmit { if store.botSetupNameValid { go(from: .identity, to: .task) } }
                .accessibilityLabel("名字").accessibilityIdentifier("bot-setup-name")
            TextField("职责（可选）", text: $store.botSetup.role).font(Theme.sans(13)).foregroundStyle(Theme.secondary).focused($focus, equals: .role)
                .frame(height: 20)
                .onSubmit { if store.botSetupNameValid { go(from: .identity, to: .task) } }.accessibilityLabel("职责（可选）")
        }.textFieldStyle(.plain).multilineTextAlignment(.center).disabled(locked)
    }
    private var firstTask: some View {
        let owner = store.profile
        return VStack(spacing: 12) {
            BotHomeAttachments(step: .task, afterVideoRemoval: { taskFocusRevision += 1 }).disabled(locked)
            NativeComposer(text: $store.botSetup.goal, height: .constant(108), enabled: !locked && step == .task && store.botHomeVisible,
                placeholder: InterfaceLanguage.text("第一件事（可选）"), fontSize: 13, minimumHeight: 108, verticalInset: 11,
                focusRevision: taskFocusRevision,
                shouldFocus: { store.profile == owner && store.botHomeVisible && step == .task && !locked && !store.botSetupShowsAppearance },
                editIdentity: "bot-setup-task:" + owner, submitOnReturn: false,
                onQueue: { advance(from: .task) }, onPasteAttachments: store.pasteBotHomeAttachments,
                onFocusChange: { taskFocused = $0 },
                onTextEdit: { before, after, range in
                    guard store.profile == owner, store.botHomeVisible, step == .task, !locked else { return }
                    store.applyBotHomeComposerEdit(before: before, after: after, range: range)
                }, accessibilityID: "bot-setup-task", onSubmit: {})
                .accessibilityLabel("第一件事")
                .padding(.horizontal, 9).frame(height: 108).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(taskFocused ? Theme.clay.opacity(0.45) : Theme.border, lineWidth: 0.5))
                .animation(reduced ? nil : BotMotion.state, value: taskFocused)
            if store.botSetupCreatedID == nil {
                HStack(spacing: 6) {
                    suggestion("整理日程", "帮我整理日程，并安排需要的提醒。")
                    suggestion("做个网页", "一起做一个网页，按需要分工协作。")
                    suggestion("研究资料", "帮我研究一个主题，整理资料和结论。")
                }.disabled(busy)
            }
        }
    }
    private func actions(for captured: BotHomeStep) -> some View {
        HStack {
            Button("返回") {
                guard store.botHomeVisible, step == captured, !busy else { return }
                if store.botSetupCreatedID != nil { store.page = .botTeam }
                else { go(from: captured, to: captured == .identity ? .welcome : .identity) }
            }.buttonStyle(ReferenceButtonStyle(radius: 8)).font(Theme.sans(12)).disabled(busy)
                .accessibilityIdentifier("bot-home-back")
            Spacer()
            Button { advance(from: captured) } label: {
                Text(InterfaceLanguage.text(primaryTitle(for: captured))).font(Theme.sans(13, weight: .medium)).contentTransition(.opacity)
                    .padding(.horizontal, 19).padding(.vertical, 10)
            }.buttonStyle(ReferenceButtonStyle(kind: .brand, radius: 22)).foregroundStyle(.white).disabled(primaryDisabled(for: captured))
                .accessibilityIdentifier("bot-home-primary").onHover { primaryHovered = $0 }
                .keyboardShortcut(step == captured && store.botHomeVisible ? KeyboardShortcut(.return, modifiers: captured == .task ? .command : []) : nil)
        }
    }
    private func primaryTitle(for captured: BotHomeStep) -> String {
        switch captured {
        case .welcome: ""
        case .identity: "继续"
        case .task: store.botSetupCreatedID != nil ? "打开 Bot" : store.botSetup.goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && store.botSetup.files.isEmpty ? "创建 Bot" : "创建并开始"
        }
    }
    private func primaryDisabled(for captured: BotHomeStep) -> Bool {
        busy || step != captured || captured == .identity && !store.botSetupNameValid || captured == .task &&
            (!store.isConnected || store.botSetupCreatedID == nil && !store.botSetupNameValid || store.botSetup.goal.count > 32000)
    }
    private func advance(from captured: BotHomeStep) {
        guard store.botHomeVisible, step == captured, !primaryDisabled(for: captured) else { return }
        switch captured {
        case .welcome: break
        case .identity: go(from: .identity, to: .task)
        case .task: Task { await store.finishBotSetup() }
        }
    }
    private func suggestion(_ title: String, _ goal: String) -> some View {
        Button {
            guard store.botHomeVisible, step == .task, !locked else { return }
            let text = InterfaceLanguage.text(goal)
            if store.botSetup.goal != text { store.playInterfaceCue(.softTap) }
            store.botSetup.goal = text; taskFocusRevision += 1
        } label: { Text(InterfaceLanguage.text(title)).font(Theme.sans(11)).padding(.horizontal, 8).padding(.vertical, 5) }
            .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 14))
    }
}

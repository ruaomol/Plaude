import SwiftUI
import PiKit
import AppKit

struct ModelPickerAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>?
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
private struct ModelSubmenuAnchorKey: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] = [:]
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue(), uniquingKeysWith: { _, next in next }) }
}
private struct ModelSubmenuAnchor: ViewModifier {
    let name: String
    @Environment(\.measuringPopover) private var measuring
    func body(content: Content) -> some View {
        content.anchorPreference(key: ModelSubmenuAnchorKey.self, value: .bounds) { measuring ? [:] : [name: $0] }
    }
}

/// Native presentation of the model inventory supplied by the active engine
/// (Pi, Codex, or Antigravity). Never invents model availability or tiers.
struct ModelPickerLayer: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    let anchor: Anchor<CGRect>
    @ViewState private var pane = ""
    @ViewState private var hoverTask: Task<Void, Never>?
    @ViewState private var query = ""
    @ViewState private var focus = -1
    @FocusState private var keyboardFocus: Bool

    private var locale: String { store.interfaceLocale }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }
    private var loadingCatalog: Bool { store.isLoading || store.codexCatalogLoading || store.antigravityCatalogLoading }
    private var unifiedCodeList: Bool { store.mode == .code }
    private var providerKind: CodeProviderMark.Kind {
        store.codeProvider == .codex ? .codex : store.codeProvider == .antigravity ? .antigravity : .pi
    }
    private var providerTitle: String {
        store.codeProvider == .codex ? "Codex" : store.codeProvider == .antigravity ? "Antigravity" : "Plaude"
    }
    private var emptyMessage: String {
        if let err = store.modelCatalogError { return ui(err) }
        if store.antigravityMode { return ui("Antigravity 暂未返回可用模型") }
        if store.codexMode { return ui("Codex 暂未返回可用模型") }
        return ui("Pi 暂未返回可用模型")
    }
    private var primary: [ModelChoice] {
        let current = store.models.first { $0.id == store.currentModelID }
        let others = store.models.filter { $0.id != current?.id }
        return Array(((current.map { [$0] }) ?? []) + others.prefix(3))
    }
    private var codeFiltered: [ModelChoice] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return store.models }
        return store.models.filter {
            ($0.displayName + " " + $0.id + " " + $0.detail).localizedCaseInsensitiveContains(trimmed)
        }
    }
    private var filtered: [ModelChoice] {
        let shown = Set(primary.map(\.id))
        return store.models.filter { !shown.contains($0.id) && (query.isEmpty || ($0.name + " " + $0.detail).localizedCaseInsensitiveContains(query)) }
    }
    private var modelsWidth: CGFloat {
        min(330, max(220, (filtered.map { ($0.displayName as NSString).size(withAttributes: [.font: Theme.nsSans(14)]).width }.max() ?? 180) + 28))
    }
    private var activeChoices: [ModelChoice] {
        if unifiedCodeList { return codeFiltered }
        return pane == "models" ? filtered : primary
    }

    var body: some View {
        GeometryReader { geometry in
            let button = geometry[anchor]
            let width = min(unifiedCodeList ? 304.0 : 352.0, geometry.size.width - 24)
            let submenuWidth: CGFloat = pane == "effort" ? 264 : modelsWidth
            ZStack(alignment: .topLeading) {
                Color.black.opacity(0.001).contentShape(Rectangle()).onTapGesture { dismiss() }
                AnchoredPopoverSurface(anchor: button, width: width, radius: 12) { mainMenu }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlayPreferenceValue(ModelSubmenuAnchorKey.self) { anchors in
                    if !unifiedCodeList, !pane.isEmpty, let row = anchors[pane] {
                        AnchoredPopoverSurface(anchor: geometry[row], width: submenuWidth, radius: 12, beside: true) {
                            Group {
                                if pane == "effort" {
                                    ReasoningMenu().environmentObject(store).task {
                                        if store.reasoning == nil && store.reasoningError == nil {
                                            await store.prepareEffortPicker()
                                        }
                                    }
                                }
                                else { moreMenu }
                            }
                        }
                    }
                }
        }.focusable().focused($keyboardFocus).onAppear { keyboardFocus = true }
            .onDisappear { hoverTask?.cancel() }
            .onExitCommand { if !pane.isEmpty { pane = "" } else { dismiss() } }
            .onMoveCommand { direction in
                if !unifiedCodeList && direction == .right && store.models.count > primary.count { pane = "models"; focus = 0 }
                else if !unifiedCodeList && direction == .left { pane = ""; focus = -1 }
                else if direction == .down { focus = min(focus + 1, max(0, activeChoices.count - 1)) }
                else if direction == .up { focus = max(0, focus - 1) }
            }
            .onKeyPress(.return) {
                let choices = activeChoices
                if choices.indices.contains(focus) { choose(choices[focus]) }
                return .handled
            }
    }

    private var mainMenu: some View {
        VStack(spacing: 2) {
            if unifiedCodeList {
                HStack(spacing: 7) {
                    CodeProviderMark(kind: providerKind, size: 13.5, accent: true)
                    Text(providerTitle)
                        .font(Theme.sans(12, weight: .medium))
                        .foregroundStyle(Theme.secondary)
                    Spacer(minLength: 4)
                    if !store.models.isEmpty {
                        Text("\(store.models.count)")
                            .font(Theme.sans(11))
                            .foregroundStyle(Theme.quiet)
                            .monospacedDigit()
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 4)

                if store.models.count > 6 {
                    HStack(spacing: 6) {
                        CDSIcon(symbol: "Search", size: 13).foregroundStyle(Theme.quiet)
                        TextField(ui("搜索模型"), text: $query)
                            .textFieldStyle(.plain)
                            .font(Theme.sans(12))
                        if !query.isEmpty {
                            Button { query = "" } label: {
                                CDSIcon(symbol: "X", size: 11).foregroundStyle(Theme.quiet)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(Theme.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                }
            }

            if store.models.isEmpty {
                ZStack {
                    if !loadingCatalog {
                        Text(emptyMessage)
                            .font(Theme.sans(12.5))
                            .foregroundStyle(Theme.quiet)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ProviderLoadingView(kind: unifiedCodeList ? providerKind : .pi, active: loadingCatalog, label: "正在读取可用模型…", size: 22)
                }
                .padding(14)
                .frame(minHeight: 76)
                if store.modelCatalogError != nil {
                    menuAction(ui("重试"), icon: "ArrowClockwise") { Task { await store.prepareModelPicker() } }
                }
            } else if unifiedCodeList {
                let choices = codeFiltered
                if choices.isEmpty {
                    Text(ui("未找到匹配模型"))
                        .font(Theme.sans(12))
                        .foregroundStyle(Theme.quiet)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 14)
                } else {
                    let rowHeight: CGFloat = 46
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(Array(choices.enumerated()), id: \.element.id) { index, model in
                                ModelOption(
                                    model: model,
                                    selected: model.id == store.currentModelID,
                                    detail: true,
                                    compact: true,
                                    focused: focus == index
                                ) { choose(model) }
                            }
                        }
                    }
                    .scrollIndicators(.automatic)
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: min(312, CGFloat(choices.count) * rowHeight))
                }
            } else {
                ForEach(Array(primary.enumerated()), id: \.element.id) { index, model in
                    ModelOption(model: model, selected: model.id == store.currentModelID, detail: true, compact: false, focused: focus == index) { choose(model) }
                        .onHover { if $0 { hoverTask?.cancel(); pane = "" } }
                }
            }
            if !store.models.isEmpty, let error = store.modelCatalogError {
                Text(ui(error))
                    .font(Theme.sans(12.5))
                    .foregroundStyle(Theme.clay)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }

            if !unifiedCodeList {
                Rectangle().fill(Theme.border).frame(height: 0.5).padding(.horizontal, 10).padding(.vertical, 4)
                submenuRow(ui("思考强度"), value: store.reasoning.map { ui(effortName($0.level)) } ?? (store.isLoading ? ui("读取中…") : ui("重试")), target: "effort")
                if store.models.count > primary.count {
                    Rectangle().fill(Theme.border).frame(height: 0.5).padding(.horizontal, 10).padding(.vertical, 4)
                    submenuRow(ui("更多模型"), target: "models")
                }
            }

            Rectangle().fill(Theme.border.opacity(0.75)).frame(height: 0.5).padding(.horizontal, 8).padding(.vertical, 3)
            if store.codexMode || store.antigravityMode {
                menuAction(ui("刷新模型列表"), icon: "ArrowClockwise") { Task { await store.prepareModelPicker() } }
            } else {
                menuAction(ui("配置模型…"), icon: "Settings") { dismiss(); store.showModelCLI = true }
            }
        }
        .padding(4)
    }

    private func submenuRow(_ title: String, value: String = "", target: String) -> some View {
        Button { hoverTask?.cancel(); pane = pane == target ? "" : target; focus = -1 } label: {
            HStack { Text(title); Spacer(); Text(value).foregroundStyle(Theme.quiet); CDSIcon(symbol: "CaretRight", size: 13).foregroundStyle(Theme.quiet) }
                .font(Theme.sans(14)).padding(.horizontal, 10).frame(height: 36)
                .background(pane == target ? Theme.hover.opacity(0.65) : .clear, in: RoundedRectangle(cornerRadius: 8))
        }.buttonStyle(ModelMenuButtonStyle()).modifier(ModelSubmenuAnchor(name: target)).onHover { inside in
            hoverTask?.cancel()
            if inside { hoverTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 140_000_000) } catch { return }
                pane = target
            } }
        }.accessibilityLabel(title + (value.isEmpty ? "" : "：" + value))
    }

    private var moreMenu: some View {
        VStack(spacing: 4) {
            if filtered.count > 10 {
                HStack(spacing: 7) {
                    CDSIcon(symbol: "Search", size: 16).foregroundStyle(Theme.quiet)
                    TextField(ui("搜索模型"), text: $query).textFieldStyle(.plain).font(Theme.sans(13))
                }.padding(10)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(filtered.enumerated()), id: \.element.id) { index, model in
                        ModelOption(model: model, selected: model.id == store.currentModelID, detail: false, compact: false, focused: focus == index) { choose(model) }
                    }
                }
            }.scrollIndicators(.automatic).frame(height: min(340, CGFloat(filtered.count * 34)))
        }.padding(4)
    }

    private func menuAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).font(Theme.sans(unifiedCodeList ? 12.5 : 14))
                Spacer()
                CDSIcon(symbol: icon, size: unifiedCodeList ? 14 : 16).foregroundStyle(Theme.quiet)
            }
            .padding(.horizontal, 10)
            .frame(height: unifiedCodeList ? 32 : 36)
        }
        .buttonStyle(ModelMenuButtonStyle())
        .disabled(loadingCatalog)
    }

    private func dismiss() { store.showModelPicker = false }
    private func choose(_ model: ModelChoice) {
        guard !store.busy else { return }
        if model.id == store.currentModelID, store.codexMode || store.antigravityMode { dismiss() }
        else { Task { await store.selectModel(model) } }
    }
}

func effortName(_ level: String) -> String {
    ["none": "关闭", "minimal": "极低", "low": "低", "medium": "中等", "high": "高", "xhigh": "更高", "max": "最高", "ultra": "极致"][level] ?? level
}

func compactEffortName(_ level: String) -> String {
    ["none": "关", "minimal": "极低", "low": "低", "medium": "中", "high": "高", "xhigh": "更高", "max": "最高", "ultra": "极致"][level] ?? level
}

struct ModelOption: View {
    let model: ModelChoice
    let selected: Bool
    let detail: Bool
    let compact: Bool
    let focused: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: compact ? 2 : 3) {
                    Text(model.displayName)
                        .font(Theme.sans(compact ? 13 : 14, weight: selected ? .medium : .regular))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if detail && !model.detail.isEmpty {
                        Text(model.detail)
                            .font(Theme.sans(compact ? 11 : 12))
                            .foregroundStyle(Theme.quiet)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if detail || selected {
                    CDSIcon(symbol: "Check", size: compact ? 15 : 18)
                        .foregroundStyle(Theme.clay)
                        .opacity(selected ? 1 : 0)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: detail ? (compact ? 45 : 50) : 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModelMenuButtonStyle())
        .background(focused ? Theme.hover.opacity(0.6) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityLabel(model.name + (selected ? "，当前模型" : ""))
    }
}

private struct ModelMenuButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ReferenceButtonStyle(radius: 8).makeBody(configuration: configuration).foregroundStyle(Theme.text)
    }
}

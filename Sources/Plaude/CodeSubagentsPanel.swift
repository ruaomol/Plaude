import SwiftUI
import AppKit
import PiKit

/// Pure presentation helpers for Codex subagents: humanized titles, semantic
/// official icon mapping, localized status labels, and active-first ordering.
enum CodexSubagentPresentation {
    enum StateKind: Equatable {
        case running, pending, completed, interrupted, errored, shutdown, unknown

        var isActive: Bool { self == .running || self == .pending }
    }

    static func stateKind(for status: String) -> StateKind {
        switch status {
        case "running", "active", "inProgress": return .running
        case "pendingInit", "pending": return .pending
        case "completed": return .completed
        case "interrupted": return .interrupted
        case "errored", "failed", "notFound": return .errored
        case "shutdown": return .shutdown
        default: return .unknown
        }
    }

    static func isActive(_ subagent: CodexSubagent) -> Bool {
        stateKind(for: subagent.status).isActive
    }

    static func statusIcon(for kind: StateKind) -> String {
        switch kind {
        case .running: return "Agent"
        case .pending: return "Clock"
        case .completed: return "CheckCircle"
        case .interrupted, .shutdown: return "StopCircle"
        case .errored: return "WarningCircle"
        case .unknown: return "AgentSimple"
        }
    }

    static func statusLabel(for status: String, locale: String) -> String {
        let key: String
        switch status {
        case "pendingInit", "pending": key = "待启动"
        case "running", "active", "inProgress": key = "处理中"
        case "completed": key = "已完成"
        case "interrupted": key = "已中断"
        case "errored", "failed": key = "失败"
        case "shutdown": key = "已关闭"
        case "notFound": key = "未找到"
        default: return status.isEmpty ? InterfaceLanguage.text("子代理", locale: locale) : status
        }
        return InterfaceLanguage.text(key, locale: locale)
    }

    static func rawPath(for subagent: CodexSubagent) -> String? {
        let trimmed = subagent.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        return trimmed
    }

    static func displayTitle(for subagent: CodexSubagent, locale: String) -> String {
        let trimmed = subagent.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return InterfaceLanguage.text("子代理", locale: locale) + " " + String(subagent.id.prefix(6))
        }
        guard trimmed.hasPrefix("/") else { return trimmed }
        let parts = trimmed.split(separator: "/").map(String.init).filter { !$0.isEmpty }
        guard let leaf = parts.last, !leaf.isEmpty else { return trimmed }
        let words = leaf
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .joined(separator: " ")
        guard let first = words.first else { return leaf }
        return first.uppercased() + words.dropFirst()
    }

    static func excerpt(for text: String) -> String {
        let collapsed = text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !collapsed.isEmpty else { return "" }
        return String(collapsed.prefix(140))
    }

    /// Active subagents surface first; finished subagents show most-recent first.
    static func partition(_ subagents: [CodexSubagent]) -> (active: [CodexSubagent], finished: [CodexSubagent]) {
        var active: [CodexSubagent] = []
        var finished: [CodexSubagent] = []
        for child in subagents {
            if isActive(child) { active.append(child) }
            else { finished.append(child) }
        }
        return (active.reversed(), finished.reversed())
    }

    static func buttonTooltip(subagents: [CodexSubagent], locale: String) -> String {
        let running = subagents.filter(isActive).count
        if running > 0 {
            return InterfaceLanguage.format("子代理（%lld 进行中 · 共 %lld）", locale: locale, running, subagents.count)
        }
        return InterfaceLanguage.format("子代理（%lld）", locale: locale, subagents.count)
    }

    static func headerSummary(subagents: [CodexSubagent], locale: String) -> String {
        let running = subagents.filter(isActive).count
        if running > 0 {
            return InterfaceLanguage.format("%lld 进行中 · %lld", locale: locale, running, subagents.count)
        }
        return "\(subagents.count)"
    }
}

/// Floating Code panel for Codex subagents, sharing CodePaneStack's 12pt card
/// chrome, 40pt header rhythm, expand/collapse controls, and Claude icon tokens.
struct CodeSubagentsPanel: View {
    let subagents: [CodexSubagent]
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var selectedID: String? = nil
    @ViewState private var showFinished = true
    @ViewState private var detail: CodexThreadViewState? = nil
    @ViewState private var detailOwnerID: String? = nil
    @ViewState private var loadingDetail = false
    @ViewState private var detailError: String? = nil
    @ViewState private var stopping = false
    @ViewState private var refreshNonce = 0

    private var locale: String { store.interfaceLocale }
    private var selectedSubagent: CodexSubagent? {
        guard let selectedID else { return nil }
        return subagents.first { $0.id == selectedID }
    }
    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack(alignment: .topLeading) {
                if let child = selectedSubagent {
                    CodexSubagentDetailView(
                        subagent: child,
                        detail: detailOwnerID == child.id ? detail : nil,
                        loading: loadingDetail && detailOwnerID == child.id,
                        error: detailOwnerID == child.id ? detailError : nil,
                        stopping: stopping,
                        expanded: store.codeExpandedPane == "subagents",
                        locale: locale,
                        onRetry: { refreshNonce &+= 1 },
                        onStop: { turnID in Task { await stopSubagent(child.id, turnID: turnID) } }
                    )
                    .id(child.id)
                    .transition(AppMotion.detail(reduced: reduced, forward: true))
                } else {
                    listContent
                        .transition(AppMotion.detail(reduced: reduced, forward: false))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.surface)
            .animation(reduced ? nil : AppMotion.panel, value: selectedID)
        }
        .accessibilityIdentifier("code.subagents-panel")
        .task(id: "\(store.sessionID ?? ""):\(subagents.map(\.id).joined(separator: ","))") {
            await store.refreshCodexSubagentLabels()
        }
        .task(id: "\(store.sessionID ?? ""):\(selectedID ?? ""):\(refreshNonce)") {
            guard let id = selectedID else { return }
            await loadDetail(id)
        }
        .onChange(of: store.sessionID) { _, _ in
            selectedID = nil
            detail = nil
            detailOwnerID = nil
            detailError = nil
            loadingDetail = false
            stopping = false
        }
        .onChange(of: subagents.map(\.id)) { _, ids in
            if let selectedID, !ids.contains(selectedID) {
                self.selectedID = nil
                self.detail = nil
                self.detailOwnerID = nil
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if let child = selectedSubagent {
                Button {
                    selectedID = nil
                    detailError = nil
                } label: {
                    CDSIcon(symbol: "ArrowLeft", size: 13).frame(width: 24, height: 26)
                }
                .buttonStyle(SidebarButtonStyle())
                .foregroundStyle(Theme.secondary)
                .help(ui("返回"))
                .accessibilityLabel(ui("返回"))

                CDSIcon(symbol: "Agent", size: 14)
                    .foregroundStyle(Theme.secondary)
                Text(CodexSubagentPresentation.displayTitle(for: child, locale: locale))
                    .font(Theme.sans(13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            } else {
                CDSIcon(symbol: "AgentsSimple", size: 15)
                    .foregroundStyle(Theme.secondary)
                Text(ui("子代理"))
                    .font(Theme.sans(13, weight: .medium))
                    .foregroundStyle(Theme.text)
                if !subagents.isEmpty {
                    Text(CodexSubagentPresentation.headerSummary(subagents: subagents, locale: locale))
                        .font(Theme.sans(11.5))
                        .foregroundStyle(Theme.quiet)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                if selectedID != nil {
                    refreshNonce &+= 1
                } else {
                    Task { await store.refreshCodexSubagentLabels() }
                }
            } label: {
                CDSIcon(symbol: "ArrowClockwise", size: 13).frame(width: 26, height: 26)
            }
            .buttonStyle(SidebarButtonStyle())
            .foregroundStyle(Theme.secondary)
            .help(ui("刷新"))
            .accessibilityLabel(ui("刷新"))

            if store.codePaneSessionIDs.count <= 1 {
                let expanded = store.codeExpandedPane == "subagents"
                Button { store.codeExpandedPane = expanded ? nil : "subagents" } label: {
                    CDSIcon(symbol: expanded ? "Collapse" : "Expand", size: 13).frame(width: 26, height: 26)
                }
                .buttonStyle(SidebarButtonStyle())
                .foregroundStyle(Theme.secondary)
                .help(ui(expanded ? "还原大小" : "展开"))
                .accessibilityLabel(ui(expanded ? "还原大小" : "展开"))
            }

            Button {
                if store.codeExpandedPane == "subagents" { store.codeExpandedPane = nil }
                store.showCodeSubagents = false
            } label: {
                CDSIcon(symbol: "X", size: 13).frame(width: 26, height: 26)
            }
            .buttonStyle(SidebarButtonStyle())
            .foregroundStyle(Theme.secondary)
            .help(ui("关闭"))
            .accessibilityLabel(ui("关闭"))
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border.opacity(0.6)).frame(height: 0.5)
        }
    }

    @ViewBuilder private var listContent: some View {
        let grouped = CodexSubagentPresentation.partition(subagents)
        if subagents.isEmpty {
            VStack(spacing: 8) {
                CDSIcon(symbol: "AgentsSimple", size: 22)
                    .foregroundStyle(Theme.quiet.opacity(0.75))
                Text(ui("当前会话暂无子代理"))
                    .font(Theme.sans(12.5))
                    .foregroundStyle(Theme.quiet)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if !grouped.active.isEmpty {
                        HStack(spacing: 5) {
                            Text(ui("进行中"))
                                .font(Theme.sans(11.5, weight: .medium))
                                .foregroundStyle(Theme.quiet)
                            Text("\(grouped.active.count)")
                                .font(Theme.sans(11))
                                .foregroundStyle(Theme.quiet.opacity(0.8))
                                .monospacedDigit()
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                        .padding(.bottom, 4)

                        ForEach(grouped.active) { child in
                            CodexSubagentRow(subagent: child, locale: locale) {
                                openSubagent(child.id)
                            }
                        }
                    }

                    if !grouped.active.isEmpty && !grouped.finished.isEmpty {
                        Rectangle()
                            .fill(Theme.border.opacity(0.55))
                            .frame(height: 0.5)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }

                    if !grouped.finished.isEmpty {
                        Button {
                            withAnimation(reduced ? nil : AppMotion.state) {
                                showFinished.toggle()
                            }
                        } label: {
                            HStack(spacing: 5) {
                                CDSIcon(symbol: showFinished ? "CaretDown" : "CaretRight", size: 10)
                                    .foregroundStyle(Theme.quiet)
                                Text(ui("已结束"))
                                    .font(Theme.sans(11.5, weight: .medium))
                                    .foregroundStyle(Theme.quiet)
                                Text("\(grouped.finished.count)")
                                    .font(Theme.sans(11))
                                    .foregroundStyle(Theme.quiet.opacity(0.8))
                                    .monospacedDigit()
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(ReferenceButtonStyle(radius: 6))
                        .accessibilityLabel(ui("已结束"))

                        if showFinished {
                            ForEach(grouped.finished) { child in
                                CodexSubagentRow(subagent: child, locale: locale) {
                                    openSubagent(child.id)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func openSubagent(_ id: String) {
        detailError = nil
        if detailOwnerID != id {
            detail = nil
            detailOwnerID = id
        }
        selectedID = id
    }

    private func loadDetail(_ id: String) async {
        let session = store.sessionID
        detailOwnerID = id
        loadingDetail = true
        detailError = nil
        defer {
            if selectedID == id && store.sessionID == session {
                loadingDetail = false
            }
        }
        do {
            let loaded = try await store.loadCodexSubagentDetail(id)
            guard !Task.isCancelled, selectedID == id, store.sessionID == session else { return }
            detail = loaded
        } catch {
            guard !Task.isCancelled, selectedID == id, store.sessionID == session else { return }
            detailError = error.localizedDescription
        }
    }

    private func stopSubagent(_ id: String, turnID: String) async {
        let session = store.sessionID
        stopping = true
        detailError = nil
        defer { stopping = false }
        do {
            try await store.stopCodexSubagent(id, turnID: turnID)
            guard selectedID == id, store.sessionID == session else { return }
            refreshNonce &+= 1
        } catch {
            guard selectedID == id, store.sessionID == session else { return }
            detailError = error.localizedDescription
        }
    }
}

/// Leading semantic icon tile for a subagent state. Uses official Claude glyphs
/// and the authentic SparkLoadingView for active work — never pulsing dots.
private struct CodexSubagentIconTile: View {
    let kind: CodexSubagentPresentation.StateKind
    var size: CGFloat = 28

    private var tileBackground: Color {
        switch kind {
        case .running: return Theme.softClay.opacity(0.55)
        case .errored: return Theme.softClay.opacity(0.45)
        case .completed: return Theme.hover.opacity(0.9)
        case .pending, .interrupted, .shutdown, .unknown: return Theme.hover.opacity(0.75)
        }
    }

    private var borderColor: Color {
        switch kind {
        case .running: return Theme.clay.opacity(0.22)
        case .errored: return Theme.clay.opacity(0.18)
        default: return Theme.border.opacity(0.45)
        }
    }

    private var iconColor: Color {
        switch kind {
        case .running, .errored: return Theme.clay
        case .completed: return Theme.success
        case .pending: return Theme.secondary
        case .interrupted, .shutdown, .unknown: return Theme.quiet
        }
    }

    var body: some View {
        let glyphSize = round(size * 0.5)
        let radius = round(size * 0.25)
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(tileBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(borderColor, lineWidth: 0.5)
                )
            if kind == .running {
                ProviderLoadingView(kind: .codex, active: true, label: "处理中", size: glyphSize + 2, delay: 0)
            } else {
                CDSIcon(symbol: CodexSubagentPresentation.statusIcon(for: kind), size: glyphSize)
                    .foregroundStyle(iconColor)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct CodexSubagentRow: View {
    let subagent: CodexSubagent
    let locale: String
    let open: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var hovered = false

    private var kind: CodexSubagentPresentation.StateKind { CodexSubagentPresentation.stateKind(for: subagent.status) }
    private var title: String { CodexSubagentPresentation.displayTitle(for: subagent, locale: locale) }
    private var statusText: String { CodexSubagentPresentation.statusLabel(for: subagent.status, locale: locale) }
    private var excerpt: String { CodexSubagentPresentation.excerpt(for: subagent.text) }
    private var secondaryMeta: String {
        [subagent.role, subagent.model]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
    private var tooltip: String {
        [title, CodexSubagentPresentation.rawPath(for: subagent), statusText, secondaryMeta]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                CodexSubagentIconTile(kind: kind, size: 28)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(Theme.sans(13, weight: .medium))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    HStack(spacing: 4) {
                        Text(statusText)
                            .foregroundStyle(kind == .running || kind == .errored ? Theme.clay : Theme.quiet)
                        if !secondaryMeta.isEmpty {
                            Text("·")
                                .foregroundStyle(Theme.quiet.opacity(0.65))
                            Text(secondaryMeta)
                                .foregroundStyle(Theme.quiet)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }
                    }
                    .font(Theme.sans(11.5))

                    if !excerpt.isEmpty {
                        Text(excerpt)
                            .font(Theme.sans(11))
                            .foregroundStyle(Theme.secondary.opacity(0.78))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                CDSIcon(symbol: "CaretRight", size: 12)
                    .foregroundStyle(Theme.quiet)
                    .opacity(hovered ? 0.9 : 0)
                    .offset(x: hovered && !reduced ? 1 : 0)
                    .padding(.top, 9)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(ReferenceButtonStyle(radius: 8))
        .onHover { hovered = $0 }
        .animation(reduced ? nil : AppMotion.hover, value: hovered)
        .help(tooltip)
        .accessibilityLabel(tooltip)
    }
}

private struct CodexSubagentDetailView: View {
    let subagent: CodexSubagent
    let detail: CodexThreadViewState?
    let loading: Bool
    let error: String?
    let stopping: Bool
    let expanded: Bool
    let locale: String
    let onRetry: () -> Void
    let onStop: (String) -> Void

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    private var effectiveStatus: String {
        if let detail {
            if detail.running { return "running" }
            if !detail.status.isEmpty && detail.status != "idle" { return detail.status }
        }
        return subagent.status
    }
    private var kind: CodexSubagentPresentation.StateKind { CodexSubagentPresentation.stateKind(for: effectiveStatus) }
    private var statusText: String { CodexSubagentPresentation.statusLabel(for: effectiveStatus, locale: locale) }
    private var roleText: String {
        let candidate = detail?.row.agentRole ?? ""
        return candidate.isEmpty ? subagent.role : candidate
    }
    private var modelText: String {
        let candidate = detail?.row.model ?? ""
        return candidate.isEmpty ? subagent.model : candidate
    }
    private var rawPath: String? { CodexSubagentPresentation.rawPath(for: subagent) }

    var body: some View {
        VStack(spacing: 0) {
            metadataBar
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if let error, !error.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            CDSIcon(symbol: "WarningCircle", size: 14)
                                .foregroundStyle(Theme.clay)
                                .padding(.top, 1)
                            Text(error)
                                .font(Theme.sans(12))
                                .foregroundStyle(Theme.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                            Button(ui("重试"), action: onRetry)
                                .font(Theme.sans(11.5, weight: .medium))
                                .padding(.horizontal, 8)
                                .frame(height: 24)
                                .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 6))
                        }
                        .padding(10)
                        .background(Theme.softClay.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }

                    if let detail, !detail.messages.isEmpty {
                        ForEach(detail.messages) { entry in
                            CodexSubagentMessageRow(entry: entry, locale: locale)
                        }
                    } else if loading {
                        HStack(spacing: 8) {
                            ProviderLoadingView(kind: .codex, active: true, label: "正在加载子代理记录…", size: 17, delay: 0.08)
                            Text(ui("正在加载子代理记录…"))
                                .font(Theme.sans(12))
                                .foregroundStyle(Theme.quiet)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 28)
                    } else if !subagent.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        MarkdownView(text: subagent.text, compact: true)
                            .padding(10)
                            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(Theme.border.opacity(0.55), lineWidth: 0.5)
                            )
                    } else if error == nil {
                        VStack(spacing: 6) {
                            if kind == .running {
                                ProviderLoadingView(kind: .codex, active: true, label: "处理中", size: 19, delay: 0)
                            } else {
                                CDSIcon(symbol: CodexSubagentPresentation.statusIcon(for: kind), size: 18)
                                    .foregroundStyle(Theme.quiet.opacity(0.8))
                            }
                            Text(ui(kind.isActive ? "正在等待子代理输出…" : "暂无输出记录"))
                                .font(Theme.sans(12))
                                .foregroundStyle(Theme.quiet)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                    }
                }
                .padding(12)
            }
            .scrollIndicators(.automatic)
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var metadataBar: some View {
        HStack(spacing: 8) {
            CodexSubagentIconTile(kind: kind, size: 22)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(statusText)
                        .font(Theme.sans(12, weight: .medium))
                        .foregroundStyle(kind == .running || kind == .errored ? Theme.clay : Theme.text)
                    if !roleText.isEmpty {
                        Text("·").foregroundStyle(Theme.quiet.opacity(0.7))
                        Text(roleText).foregroundStyle(Theme.secondary)
                    }
                    if !modelText.isEmpty {
                        Text("·").foregroundStyle(Theme.quiet.opacity(0.7))
                        Text(modelText)
                            .foregroundStyle(Theme.quiet)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .font(Theme.sans(11.5))

                if let rawPath, expanded {
                    Text(rawPath)
                        .font(Theme.sans(10.5, design: .monospaced))
                        .foregroundStyle(Theme.quiet)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let detail, detail.running, let turnID = detail.turnID, !turnID.isEmpty {
                Button {
                    onStop(turnID)
                } label: {
                    HStack(spacing: 4) {
                        CDSIcon(symbol: "StopFilled", size: 10)
                        Text(ui(stopping ? "正在停止…" : "停止"))
                            .font(Theme.sans(11.5, weight: .medium))
                    }
                    .foregroundStyle(Theme.clay)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                }
                .buttonStyle(ReferenceButtonStyle(kind: .secondary, radius: 6))
                .disabled(stopping)
                .help(ui("停止子代理"))
                .accessibilityLabel(ui("停止子代理"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Theme.canvas)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Theme.border.opacity(0.55)).frame(height: 0.5)
        }
    }
}

private struct CodexSubagentMessageRow: View {
    let entry: CodexEntry
    let locale: String
    @ViewState private var copied = false

    private func ui(_ key: String) -> String { InterfaceLanguage.text(key, locale: locale) }

    var body: some View {
        switch entry.role {
        case "user":
            VStack(alignment: .leading, spacing: 4) {
                Text(ui("任务说明"))
                    .font(Theme.sans(11, weight: .medium))
                    .foregroundStyle(Theme.quiet)
                Text(entry.text)
                    .font(Theme.sans(12.5))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.border.opacity(0.65), lineWidth: 0.5)
            )
        case "tool":
            CodexSubagentToolRow(entry: entry, locale: locale)
        default:
            let heading = entry.role == "reasoning" ? "思考过程" : entry.role == "plan" ? "计划" : "输出"
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    CDSIcon(symbol: entry.role == "plan" ? "Checklist" : "Agent", size: 12)
                        .foregroundStyle(Theme.quiet)
                    Text(ui(heading))
                        .font(Theme.sans(11, weight: .medium))
                        .foregroundStyle(Theme.quiet)
                    Spacer(minLength: 0)
                    if !entry.text.isEmpty {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(entry.text, forType: .string)
                            copied = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                        } label: {
                            CDSIcon(symbol: copied ? "Check" : "Copy", size: 12)
                                .frame(width: 22, height: 22)
                        }
                        .buttonStyle(SidebarButtonStyle())
                        .foregroundStyle(Theme.quiet)
                        .help(ui(copied ? "已复制" : "复制"))
                        .accessibilityLabel(ui(copied ? "已复制" : "复制"))
                    }
                }
                MarkdownView(text: entry.text, compact: true)
            }
            .padding(10)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Theme.border.opacity(0.5), lineWidth: 0.5)
            )
        }
    }
}

private struct CodexSubagentToolRow: View {
    let entry: CodexEntry
    let locale: String
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var expanded = false

    private var iconName: String {
        switch entry.label {
        case "Terminal": return "CommandLinePrompt"
        case "Changes": return "ChangesPlusMinus"
        default:
            if entry.label.hasPrefix("Codex") { return "Agent" }
            return "Tool"
        }
    }
    private var hasDetail: Bool { !entry.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var summary: String {
        let line = CodexSubagentPresentation.excerpt(for: entry.text)
        return line.isEmpty ? entry.label : line
    }
    private var kind: CodexSubagentPresentation.StateKind { CodexSubagentPresentation.stateKind(for: entry.status) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                guard hasDetail else { return }
                withAnimation(reduced ? nil : AppMotion.state) { expanded.toggle() }
            } label: {
                HStack(spacing: 8) {
                    CDSIcon(symbol: iconName, size: 13)
                        .foregroundStyle(Theme.secondary)
                        .frame(width: 16)
                    Text(summary)
                        .font(Theme.sans(12, design: entry.label == "Terminal" ? .monospaced : .default))
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if kind == .running {
                        ProviderLoadingView(kind: .codex, active: true, label: "处理中", size: 13, delay: 0)
                    } else if kind == .errored {
                        CDSIcon(symbol: "WarningCircle", size: 12).foregroundStyle(Theme.clay)
                    } else if kind == .completed {
                        CDSIcon(symbol: "CheckCircle", size: 12).foregroundStyle(Theme.success.opacity(0.85))
                    }
                    if hasDetail {
                        CDSIcon(symbol: expanded ? "CaretDown" : "CaretRight", size: 10)
                            .foregroundStyle(Theme.quiet)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(ReferenceButtonStyle(radius: 7))
            .disabled(!hasDetail)

            if expanded && hasDetail {
                ScrollView(.horizontal) {
                    Text(String(entry.detail.prefix(8000)))
                        .font(Theme.sans(11, design: .monospaced))
                        .foregroundStyle(Theme.secondary)
                        .textSelection(.enabled)
                        .padding(8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Theme.border.opacity(0.5), lineWidth: 0.5)
                )
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
        }
        .background(Theme.hover.opacity(0.45), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

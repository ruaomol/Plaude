import SwiftUI
import AppKit

/// Transient tools and the retained session rail share one unified vertical
/// stack so panels never overlap each other and always divide height cleanly.
struct CodePaneStack: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @ObservedObject var state: WorkspaceState
    var availableHeight: CGFloat = 600
    var includeEnvironment = false
    @ViewState private var railHeight: CGFloat = 0
    @ViewState private var measured: [String: CGFloat] = [:]

    private func shown(_ id: String) -> Bool { store.codeExpandedPane == nil || store.codeExpandedPane == id }
    private var envVisible: Bool { includeEnvironment && store.showCodeEnvironment && shown("environment") }
    private var toolIDs: [String] {
        [("subagents", store.codeProvider == .codex && store.showCodeSubagents), ("changes", store.showCodeChanges), ("files", store.showInspector), ("preview", store.previewFile != nil), ("terminal", store.showCodeTerminal)]
            .filter { $0.1 && shown($0.0) }.map(\.0)
    }
    private var ids: [String] { (envVisible ? ["environment"] : []) + toolIDs }

    private func preferred(_ id: String) -> CGFloat {
        switch id {
        case "environment": return min(340, max(240, availableHeight * 0.56))
        case "subagents": return min(420, max(196, CGFloat(92 + min(store.activeCodexSubagents.count, 6) * 52)))
        case "changes": return min(360, measured[id] ?? CGFloat(80 + state.changes.count * 32))
        case "files": return min(360, measured[id] ?? CGFloat(100 + state.browserRows.count * 28))
        case "terminal": return 270
        default: return 320
        }
    }

    private var needsScroll: Bool { availableHeight < CGFloat(ids.count) * 120 + CGFloat(max(0, ids.count - 1)) * 8 }
    private func height(_ id: String) -> CGFloat {
        if store.codeExpandedPane != nil { return availableHeight }
        let desired = ids.map { max(100, preferred($0)) }, gaps = CGFloat(max(0, ids.count - 1)) * 8
        if needsScroll { return min(240, max(120, preferred(id))) }
        let spare = max(0, availableHeight - gaps - CGFloat(ids.count) * 100)
        let wanted = desired.reduce(0, +) - CGFloat(ids.count) * 100
        return 100 + max(0, preferred(id) - 100) * min(1, spare / max(1, wanted))
    }

    @ViewBuilder private func card(_ id: String) -> some View {
        Group {
            switch id {
            case "subagents": CodeSubagentsPanel(subagents: store.activeCodexSubagents)
            case "changes": CodeChangesPanel(state: state)
            case "files": CodeFilesPanel(state: state)
            case "preview": if let file = store.previewFile { FilePreviewPanel(file: file) }
            default: CodeShellPanel(session: store.codeShells.session(store.workspace))
            }
        }
        .modifier(CodePaneCard())
        .frame(height: height(id))
        .transition(AppMotion.sidePanel(reduced: reduced))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if includeEnvironment {
                    // Reveal the panel through a clip. Never resize the live
                    // document to zero and back while the stack is opening.
                    let height = envVisible ? height("environment") : railHeight
                    CodeSessionRail(state: state, presented: envVisible)
                        .modifier(CodePaneCard(floating: true, surface: Theme.canvas))
                        .frame(height: height)
                        .animation(nil, value: envVisible)
                        .onChange(of: height, initial: true) { _, size in
                            if envVisible { railHeight = size }
                        }
                        .frame(height: envVisible ? height : 0, alignment: .top)
                        .clipped()
                        .opacity(envVisible ? 1 : 0)
                        .allowsHitTesting(envVisible)
                        .accessibilityHidden(!envVisible)
                        .padding(.bottom, envVisible && !toolIDs.isEmpty ? 8 : 0)
                }
                VStack(spacing: 8) {
                    ForEach(toolIDs, id: \.self) { card($0) }
                }
            }
            .padding(.bottom, needsScroll ? 2 : 0)
        }
        .scrollIndicators(.hidden)
        .scrollDisabled(!needsScroll)
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: ids.isEmpty ? 0 : max(0, availableHeight), alignment: .top)
        .environment(\.codePanelSizeReporter, { id, height in
            guard ids.contains(id), height.isFinite, height > 0, abs((measured[id] ?? 0) - height) > 1 else { return }
            measured[id] = height
        })
        .background(CodePanelOutsideClick(active: !toolIDs.isEmpty) { store.dismissCodePanels() })
        .animation(reduced ? nil : AppMotion.layout, value: ids)
        .animation(reduced ? nil : AppMotion.layout, value: store.codeExpandedPane)
        .accessibilityIdentifier("code.floating-panels")
    }
}

struct CodePaneCard: ViewModifier {
    var floating = true
    var surface: Color = Theme.surface
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: floating ? 12 : 0, style: .continuous)
        content.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(surface, in: shape)
            .clipShape(shape)
            .overlay(shape.stroke(Theme.border.opacity(floating ? 0.9 : 0), lineWidth: 0.65).allowsHitTesting(false))
    }
}

private struct CodePanelSizeReporterKey: EnvironmentKey {
    static let defaultValue: ((String, CGFloat) -> Void)? = nil
}
extension EnvironmentValues {
    var codePanelSizeReporter: ((String, CGFloat) -> Void)? {
        get { self[CodePanelSizeReporterKey.self] }
        set { self[CodePanelSizeReporterKey.self] = newValue }
    }
}
extension AppStore {
    func dismissCodePanels() {
        showCodeSubagents = false
        showCodeChanges = false; showInspector = false
        showCodeTerminal = false; previewFile = nil
        if codeExpandedPane != "environment" { codeExpandedPane = nil }
    }
}

/// Observe without swallowing the original click. Toolbar clicks keep their
/// normal toggle semantics; nested native menus and other windows are exempt.
struct CodePanelOutsideClick: NSViewRepresentable {
    let active: Bool
    let dismiss: () -> Void
    final class Anchor: NSView { override func hitTest(_ point: NSPoint) -> NSView? { nil } }
    final class Coordinator {
        weak var view: NSView?
        var active = false
        var dismiss: (() -> Void)?
        var monitor: Any?
    }
    static func isOutside(_ point: NSPoint, bounds: NSRect) -> Bool {
        !bounds.contains(point) && point.y <= bounds.maxY+4
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = Anchor(); context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak coordinator = context.coordinator] event in
            guard let coordinator, coordinator.active, let view = coordinator.view,
                  let window = view.window, event.window === window,
                  NSApp.modalWindow == nil, NSApp.currentEvent?.type != .keyDown else { return event }
            let point = view.convert(event.locationInWindow, from: nil)
            if Self.isOutside(point, bounds: view.bounds) { coordinator.dismiss?() }
            return event
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.active = active; context.coordinator.dismiss = dismiss
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
}

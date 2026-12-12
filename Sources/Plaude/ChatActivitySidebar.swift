import SwiftUI
import AppKit
import PiKit

struct ChatWorkspace<Header: View, Conversation: View>: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewBuilder var header: () -> Header
    @ViewBuilder var conversation: () -> Conversation
    var body: some View {
        GeometryReader { geometry in
            let panelWidth = min(328,geometry.size.width)
            let inline = geometry.size.width >= 780
            let conversationWidth = geometry.size.width - (inline && store.showChatActivity ? panelWidth : 0)
            HStack(spacing:0) {
                VStack(spacing:0) {
                    if store.previewFile == nil || !store.previewExpanded { header() }
                    conversation()
                }.environment(\.plaudeContentWidth,conversationWidth)
                    .frame(maxWidth:.infinity,maxHeight:.infinity)
                Color.clear.frame(width: inline && store.showChatActivity ? panelWidth : 0)
            }.frame(maxWidth:.infinity,maxHeight:.infinity)
                .overlay(alignment:.trailing) {
                    RetainedSidePanel(presented: store.showChatActivity, width: panelWidth) {
                        ChatActivitySidebar()
                            .overlay(alignment:.leading) { Rectangle().fill(Color.primary.opacity(0.06)).frame(width:0.5) }
                    }
                }.animation(reduceMotion ? nil : AppMotion.layout,value:store.showChatActivity)
                .animation(reduceMotion ? nil : AppMotion.layout,value:inline)
                .background(ActivitySidebarOutsideClick(active:store.showChatActivity,sidebarWidth:panelWidth) {
                    store.showChatActivity = false
                }.allowsHitTesting(false))
        }
    }
}

/// Observe outside clicks without placing a hit-blocking layer over the chat.
struct ActivitySidebarOutsideClick: NSViewRepresentable {
    let active: Bool
    let sidebarWidth: CGFloat
    let dismiss: () -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak coordinator = context.coordinator] event in
            guard let coordinator, coordinator.active, let view = coordinator.view,
                  let window = view.window, event.window === window else { return event }
            let point = view.convert(event.locationInWindow, from: nil)
            if view.bounds.contains(point), point.x < view.bounds.maxX - coordinator.sidebarWidth {
                coordinator.dismiss?()
            }
            return event
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.active = active
        context.coordinator.sidebarWidth = sidebarWidth
        context.coordinator.dismiss = dismiss
    }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
    }
    final class Coordinator {
        weak var view: NSView?
        var monitor: Any?
        var active = false
        var sidebarWidth: CGFloat = 0
        var dismiss: (() -> Void)?
    }
}

struct ChatActivitySidebar: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var projection: [String: Any] = [:]
    @ViewState private var files: [String: LocalArtifact] = [:]
    private struct Revision: Equatable {
        let session: String?, workspace: String, items: [TranscriptItem], attachments: [String]
    }
    private var revision: Revision { Revision(session: store.sessionID, workspace: store.workspace, items: store.transcript.items.filter { $0.kind == .tool || $0.kind == .user }, attachments: store.attachments.map(\.id)) }
    var body: some View {
        var activity = projection
        activity["plan"] = store.transcript.plan.map { ["content": $0["content"].string, "status": $0["status"].string, "activeForm": $0["activeForm"].string] }
        let snapshot: [String: Any] = ["scene": "activity", "locale": store.interfaceLocale, "sessionID": store.sessionID ?? "",
            "presented": store.showChatActivity, "running": store.isRunning, "activity": activity,
            "disclosure": CodePanelPreferences.disclosures("activity")]
        return CodePanelWebSurface(snapshot: snapshot) { action, value in
            guard store.showChatActivity else { return }
            switch action {
            case "activityFile": if let file = files[value] { store.previewFile = file }
            case "activityFolder": NSWorkspace.shared.open(URL(fileURLWithPath: store.workspace))
            case "disclosure": CodePanelPreferences.remember(value, scope: "activity")
            case "error": store.error = "任务活动面板：" + value
            default: break
            }
        }.task(id: revision) {
            let observed = TaskActivitySnapshot(items: store.transcript.items, workspace: store.workspace, attachments: store.attachments.map(\.url))
            let outputs = observed.outputs.sorted { $0.modifiedAt < $1.modifiedAt }, outputIDs = Set(outputs.map(\.id))
            let references = observed.references.filter { !outputIDs.contains($0.id) }
            files = Dictionary((outputs + references).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            func payload(_ file: LocalArtifact) -> [String: Any] { ["filePath": file.id, "fileName": file.name, "title": file.presentationTitle] }
            projection = ["outputs": outputs.map(payload), "references": references.map(payload), "skills": observed.skills]
        }.onExitCommand { store.showChatActivity = false }
            .accessibilityLabel(InterfaceLanguage.text("任务活动侧栏"))
    }
}

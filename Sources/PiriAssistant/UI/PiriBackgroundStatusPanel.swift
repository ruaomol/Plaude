import AppKit
import SwiftUI

/// Read-only projection of an already accepted task. Never takes focus or covers native input.
@MainActor
final class PiriBackgroundStatusPanel {
    struct State: Equatable {
        let id: String
        let title: String
        let activity: String

        static func current(items: [PiriBackgroundTaskItem], handoffs: [CuetHandoffRecord],
                            channel: String) -> Self? {
            let local = items.last { $0.channelID == channel && $0.isActive }
            let remote = handoffs
                .filter { $0.channelID == channel && $0.kind == .duetTask && $0.status == .running }
                .max { $0.createdAt < $1.createdAt }
            if let remote, local.map({ $0.startedAt < remote.createdAt }) ?? true {
                return .init(id: remote.id, title: remote.title, activity: "Duet 正在处理")
            }
            if let local {
                return .init(id: local.inputID, title: local.title,
                             activity: local.liveActivity ?? "正在后台处理")
            }
            return nil
        }
    }

    private var panel: NSPanel?
    private var host: NSHostingView<Badge>?
    private var state: State?

    func show(_ state: State?, near anchor: CGRect?, mark: CuetConversationActivityMark?) {
        guard let state, let screen = NSScreen.screens.first(where: { screen in
            anchor.map { screen.frame.intersects($0) } ?? false
        }) ?? NSScreen.main else {
            hide()
            return
        }
        let visible = screen.visibleFrame
        let size = CGSize(width: 252, height: 54)
        let frame = CGRect(x: visible.maxX - size.width - 12, y: visible.maxY - size.height - 9,
                           width: size.width, height: size.height)
        if let panel, let host {
            if self.state != state { host.rootView = Badge(state: state, mark: mark) }
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            self.state = state
            return
        }
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: true)
        panel.identifier = NSUserInterfaceItemIdentifier("OregairuServiceWindow")
        panel.isReleasedWhenClosed = false
        panel.isRestorable = false
        panel.sharingType = .none
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
        let host = NSHostingView(rootView: Badge(state: state, mark: mark))
        host.frame = CGRect(origin: .zero, size: size)
        panel.contentView = host
        self.panel = panel
        self.host = host
        self.state = state
        panel.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        panel = nil
        host = nil
        state = nil
    }

    struct Badge: View {
        let state: State
        let mark: CuetConversationActivityMark?
        @Environment(\.colorScheme) private var scheme
        @CuetReducedMotion private var reduced

        var body: some View {
            let palette = CuetPalette.resolve(isDark: scheme == .dark)
            HStack(spacing: 9) {
                Group {
                    if let mark { mark(false, reduced) }
                    else { CuetTaskMark(state: .running) }
                }
                .frame(width: 18, height: 18)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(state.title)
                        .font(CuetFont.sans(12, weight: .semibold))
                        .foregroundStyle(palette.ink)
                    Text(state.activity)
                        .font(CuetFont.sans(11))
                        .foregroundStyle(palette.inkSecondary)
                        .contentTransition(.opacity)
                        .animation(reduced ? nil : .easeOut(duration: 0.18), value: state.activity)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 11)
            .frame(width: 252, height: 54)
            .background(palette.card, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }
}

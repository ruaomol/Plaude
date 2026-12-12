import AppKit
import SwiftUI

private final class BotRailPreviewPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// A read-only projection of the rail's original preview card. The native child
/// supplies the unclipped surface and pointer corridor between two WK views;
/// it never owns a conversation, changes selection, or acquires keyboard focus.
@MainActor final class BotRailPreviewSurface {
    private var panel: BotRailPreviewPanel?
    private var monitor: Any?
    private var observations: [NSObjectProtocol] = []
    private var closing: Task<Void, Never>?
    private var anchor: CGRect = .zero
    private var card: CGRect = .zero
    private var valid: (() -> Bool)?
    private var dismissCallback: (() -> Void)?
    private var pointerCallback: ((Bool) -> Void)?
    private var hosting: NSHostingView<AnyView>?
    private(set) var requestID: String?

    func show(store: AppStore, kind: String, id: String, requestID: String, anchor: CGRect,
              source: NSView, dark: Bool, reduced: Bool, valid: @escaping () -> Bool,
              pointer: @escaping (Bool) -> Void, dismiss: @escaping () -> Void) {
        close()
        guard let parent = source.window, parent.isVisible, valid() else { return }
        self.requestID = requestID; self.anchor = anchor; self.valid = valid
        dismissCallback = dismiss; pointerCallback = pointer
        let window = BotRailPreviewPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.identifier = NSUserInterfaceItemIdentifier("PlaudeBotRailPreview")
        window.isReleasedWhenClosed = false; window.isOpaque = false; window.backgroundColor = .clear
        window.hasShadow = false; window.level = parent.level
        window.collectionBehavior = [.fullScreenAuxiliary, .transient]
        let root = AnyView(SidebarWebSurface(role: "botRailPreview", filter: kind + "|" + id, permissionSession: requestID,
            onHeight: { [weak self] height in self?.resize(height) },
            onPreviewPointer: { [weak self] inside in self?.setPointer(inside) })
            .environmentObject(store).environment(\.colorScheme, dark ? .dark : .light)
            .environment(\.plaudeReduceMotion, reduced))
        let host = NSHostingView(rootView: root); hosting = host; window.contentView = host
        panel = window; resize(112)
        parent.addChildWindow(window, ordered: .above)
        // orderFront, never makeKey: the user's composer/IME keeps its responder.
        window.orderFront(nil)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if [.leftMouseDown, .rightMouseDown, .scrollWheel, .keyDown, .leftMouseDragged].contains(event.type) { self.close() }
            else { self.setPointer(self.containsPointer()) }
            return event
        }
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification, NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            observations.append(NotificationCenter.default.addObserver(forName: name, object: name == NSApplication.didResignActiveNotification ? nil : parent, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        }
    }
    func refreshValidity() { if valid?() != true { close() } }
    func requestClose() { if containsPointer() { setPointer(true) } else { setPointer(false) } }
    private func setPointer(_ inside: Bool) {
        guard panel != nil else { return }
        closing?.cancel(); closing = nil
        if inside, valid?() == true { pointerCallback?(true); return }
        closing = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled, let self else { return }
            if self.valid?() == true, self.containsPointer() { self.pointerCallback?(true) }
            else { self.close() }
        }
    }
    private func containsPointer() -> Bool {
        guard panel != nil else { return false }
        let point = NSEvent.mouseLocation
        // This eight-point corridor is native because the two documents do not
        // share Floating UI's DOM safe polygon. It creates no clickable overlay.
        let corridor = CGRect(x: anchor.maxX, y: min(anchor.minY, card.minY), width: max(0, card.minX - anchor.maxX), height: max(anchor.maxY, card.maxY) - min(anchor.minY, card.minY))
        return anchor.contains(point) || card.contains(point) || corridor.contains(point)
    }
    private func resize(_ measured: CGFloat) {
        guard let panel else { return }
        let height = min(300, max(60, measured)), screen = panel.parent?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        card = CGRect(x: anchor.maxX + 8, y: anchor.midY - height / 2, width: 260, height: height)
        card.origin.x = min(max(screen.minX + 16, card.minX), screen.maxX - card.width - 16)
        card.origin.y = min(max(screen.minY + 16, card.minY), screen.maxY - card.height - 16)
        panel.setFrame(card.insetBy(dx: -16, dy: -16), display: true)
    }
    func close() {
        guard panel != nil || requestID != nil else { return }
        closing?.cancel(); closing = nil
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        observations.forEach(NotificationCenter.default.removeObserver); observations = []
        let callback = dismissCallback
        dismissCallback = nil; pointerCallback = nil; valid = nil; requestID = nil
        if let panel { panel.parent?.removeChildWindow(panel); panel.orderOut(nil); panel.close() }
        panel = nil; hosting = nil
        callback?()
    }
}

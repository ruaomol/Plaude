import AppKit

/// Keep AppKit's real controls and their native hover/full-screen behaviors,
/// aligned to the same 24-point baseline as the adjacent toolbar controls.
final class WindowChromeView: NSView {
    var frameAutosaveName = "PlaudeMainWindow"
    private static let controls: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]
    private var aligning = false
    private var pendingAlignment: UUID?
    private var windowObservers: [NSObjectProtocol] = []
    private var frameObservers: [ObjectIdentifier: NSObjectProtocol] = [:]

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        pendingAlignment = nil
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        frameObservers.values.forEach(NotificationCenter.default.removeObserver)
        frameObservers.removeAll()
        guard let window else { return }
        window.title = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Plaude"
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = NSColor(Theme.canvas)
        window.isMovableByWindowBackground = false
        window.setFrameAutosaveName(frameAutosaveName); window.tabbingMode = .disallowed
        for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification, NSWindow.didExitFullScreenNotification] {
            windowObservers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.alignTrafficLights() }
            })
        }
        alignTrafficLights()
    }

    override func layout() { super.layout(); alignTrafficLights() }

    func alignTrafficLights() {
        guard !aligning, pendingAlignment == nil, let window, !window.styleMask.contains(.fullScreen) else { return }
        let request = UUID()
        pendingAlignment = request
        // Native controls and their shared parent can report the same layout
        // change. Reconcile once after AppKit finishes that event, including
        // while the window's resize loop is tracking the pointer.
        RunLoop.main.perform(inModes: [.common, .eventTracking, .modalPanel]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.pendingAlignment == request else { return }
                self.pendingAlignment = nil
                self.applyTrafficLightAlignment()
            }
        }
    }

    private func applyTrafficLightAlignment() {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        aligning = true; defer { aligning = false }
        let buttons = Self.controls.map { window.standardWindowButton($0) }
        let visibleControls = buttons.compactMap { $0 }
        updateFrameObservers(visibleControls + visibleControls.compactMap(\.superview))
        let titlebarHeight = window.frame.height - 24
        for (index, button) in buttons.enumerated() {
            guard let button, let parent = button.superview else { continue }
            let center = parent.convert(NSPoint(x: 24 + CGFloat(index) * 23, y: titlebarHeight), from: nil)
            let point = NSPoint(x: center.x - button.frame.width / 2, y: center.y - button.frame.height / 2)
            if button.frame.origin != point { button.setFrameOrigin(point) }
        }
    }

    private func updateFrameObservers(_ views: [NSView]) {
        // AppKit can replace these views after a native titlebar transition.
        let identities = Set(views.map(ObjectIdentifier.init))
        for id in Array(frameObservers.keys) where !identities.contains(id) {
            if let observer = frameObservers.removeValue(forKey: id) {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        for view in views {
            let id = ObjectIdentifier(view)
            guard frameObservers[id] == nil else { continue }
            view.postsFrameChangedNotifications = true
            frameObservers[id] = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: view, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.alignTrafficLights() }
            }
        }
    }

    deinit {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        frameObservers.values.forEach(NotificationCenter.default.removeObserver)
    }
}

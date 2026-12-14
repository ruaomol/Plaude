import AppKit
import Carbon.HIToolbox
import Combine
import SwiftUI

/// Primary click toggles Piri and secondary click opens the quick menu.
@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let controller: PiriController
    private let settings: PiriSettings
    private let openWorkspace: () -> Void
    private let openSettings: () -> Void
    private let onLaunchInteraction: () -> Void
    private let hotKey = GlobalHotKey()
    private let backgroundStatus = PiriBackgroundStatusPanel()
    private var cancellables: Set<AnyCancellable> = []
    private lazy var idleOrbIcon = Self.makeIdleOrbIcon()
    private lazy var activeOrbIcon = Self.makeActiveOrbIcon()
    private lazy var launchPlaceholder = NSImage(size: NSSize(width: Self.orbPointSize, height: Self.orbPointSize),
                                                  flipped: false) { _ in true }
    private var launchIconPending: Bool
    private var launchIconOpacity: CGFloat = 0

    init(controller: PiriController, settings: PiriSettings,
         openWorkspace: @escaping () -> Void = {},
         openSettings: @escaping () -> Void,
         launchIconPending: Bool = false, onLaunchInteraction: @escaping () -> Void = {}) {
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        self.controller = controller
        self.settings = settings
        self.openWorkspace = openWorkspace
        self.openSettings = openSettings
        self.launchIconPending = launchIconPending
        self.onLaunchInteraction = onLaunchInteraction
        super.init()

        configureButton()
        bindState()
    }

    func stop() {
        cancellables.removeAll()
        hotKey.unregister()
        backgroundStatus.hide()
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleNone
        syncIcon(active: controller.phase.isVisible)
        button.setAccessibilityLabel("Cuet")
        button.toolTip = "点按唤起 Cuet，或拖入文件和图片"
        button.target = self
        button.action = #selector(handleStatusBarClick(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let dropHost = MenuBarDropHost(rootView: MenuBarDropReceiver { [weak self] providers in
            guard let self else { return false }
            if self.launchIconPending { self.onLaunchInteraction() }
            return self.controller.importDrop(providers)
        })
        dropHost.sizingOptions = []
        dropHost.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(dropHost)
        NSLayoutConstraint.activate([
            dropHost.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            dropHost.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            dropHost.topAnchor.constraint(equalTo: button.topAnchor),
            dropHost.bottomAnchor.constraint(equalTo: button.bottomAnchor)
        ])
    }

    func refreshBackgroundStatus() {
        let channel = controller.channelOrigin?(nil).channel ?? "main"
        let state = controller.phase == .dormant && controller.microphoneAvailable && !launchIconPending
            ? PiriBackgroundStatusPanel.State.current(items: controller.backgroundTasks.items,
                                                        handoffs: controller.handoffs.records, channel: channel)
            : nil
        backgroundStatus.show(state, near: launchDestination, mark: controller.conversationActivityMark)
    }

    private func bindState() {
        Publishers.CombineLatest3(controller.$phase.removeDuplicates(),
                                  controller.backgroundTasks.$items,
                                  controller.handoffs.$records)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshBackgroundStatus() }
            .store(in: &cancellables)
        Publishers.CombineLatest(
            controller.$phase.map(\.isVisible).removeDuplicates(),
            controller.$activeBackgroundTaskCount.map { $0 > 0 }.removeDuplicates()
        )
            .sink { [weak self] visible, bgActive in
                guard let self else { return }
                if (visible) && self.launchIconPending { self.onLaunchInteraction() }
                self.syncIcon(active: visible || bgActive)
            }
            .store(in: &cancellables)

        statusItem.button?.toolTip = "点按唤起 Cuet，或拖入文件和图片"
        settings.$hotKeyEnabled.removeDuplicates()
            .sink { [weak self] enabled in
                guard let self else { return }
                self.hotKey.configure(enabled: enabled, action: { [weak self] in
                    self?.controller.toggle()
                }, voiceWriteback: { [weak self] in
                    self?.controller.toggleVoiceWriteback()
                }, fn: { [weak self] down in self?.controller.dictateWithFn(down) })
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(settings.$wakeEnabled, settings.$wakePhrases)
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.controller.refreshWake()
            }
            .store(in: &cancellables)
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        if launchIconPending { onLaunchInteraction() }
        guard let event = NSApp.currentEvent else {
            controller.toggle()
            return
        }
        let isSecondary = event.type == .rightMouseUp
            || event.modifierFlags.contains(.control)
            || event.modifierFlags.contains(.option)

        if isSecondary {
            presentContextMenu()
        } else {
            controller.toggle()
        }
    }

    /// Screen sharing belongs to its existing call controls, not this quick menu.
    static func makeContextMenu(target: MenuBarController? = nil) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "打开 Duet", action: #selector(showWorkspaceWindow), keyEquivalent: "").target = target
        menu.addItem(withTitle: "Cuet 设置", action: #selector(showPreferences), keyEquivalent: ",").target = target
        menu.addItem(withTitle: "退出 Plaude", action: #selector(quitApp), keyEquivalent: "q").target = target
        return menu
    }

    private func presentContextMenu() {
        statusItem.menu = Self.makeContextMenu(target: self)
        statusItem.button?.performClick(nil)
        statusItem.menu = nil
    }

    @objc private func showWorkspaceWindow() { openWorkspace() }
    @objc private func showPreferences() { openSettings() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    // MARK: - Menu Bar Glass Orb

    static let orbPointSize: CGFloat = 21

    var launchImage: NSImage { idleOrbIcon }

    var launchDestination: CGRect? {
        guard statusItem.isVisible, let button = statusItem.button, !button.isHidden,
              let window = button.window, window.isVisible, !button.bounds.isEmpty else { return nil }
        let frame = window.convertToScreen(button.convert(button.bounds, to: nil))
        return frame
    }

    func setLaunchIconOpacity(_ opacity: CGFloat) {
        guard launchIconPending else { return }
        launchIconOpacity = min(1, max(0, opacity))
        if launchIconOpacity == 1 { launchIconPending = false }
        syncIcon(active: controller.phase.isVisible)
    }

    private func syncIcon(active: Bool) {
        guard let button = statusItem.button else { return }
        if launchIconPending && launchIconOpacity == 0 {
            // Keep the square slot laid out without drawing its icon before the handoff.
            if button.image !== launchPlaceholder { button.image = launchPlaceholder }
            return
        }
        let image = active ? activeOrbIcon : idleOrbIcon
        if button.image !== image { button.image = image }
        let opacity = launchIconPending ? launchIconOpacity : 1
        if button.alphaValue != opacity { button.alphaValue = opacity }
    }

    static func makeIdleOrbIcon() -> NSImage {
        PiriStatusOrbArt.image(pointSize: orbPointSize, active: false) ?? makeTemplateOrbIcon()
    }

    static func makeActiveOrbIcon() -> NSImage {
        PiriStatusOrbArt.image(pointSize: orbPointSize, active: true) ?? makeTemplateOrbIcon()
    }

    static func makeTemplateOrbIcon() -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.setStrokeColor(NSColor.black.cgColor)
            ctx.setLineWidth(1.3)
            ctx.setLineCap(.round)
            ctx.strokeEllipse(in: rect.insetBy(dx: 2.1, dy: 2.1))
            ctx.move(to: CGPoint(x: 3.3, y: 9.7))
            ctx.addCurve(to: CGPoint(x: 14.6, y: 7.2), control1: CGPoint(x: 6.7, y: 12.6),
                         control2: CGPoint(x: 10.9, y: 6.3))
            ctx.strokePath()
            return true
        }
        image.isTemplate = true
        return image
    }
}

private final class MenuBarDropHost: NSHostingView<MenuBarDropReceiver> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct MenuBarDropReceiver: View {
    let receive: ([NSItemProvider]) -> Bool

    var body: some View {
        Color.clear
            .contentShape(Rectangle())
            .onDrop(of: PiriDroppedAttachments.types, isTargeted: nil, perform: receive)
            .accessibilityHidden(true)
    }
}

/// Registers `⌥Space` (Carbon HotKey, zero TCC prompt) AND native Siri's double-press `⌘` shortcut.
@MainActor
final class GlobalHotKey {
    fileprivate static weak var activeInstance: GlobalHotKey?
    private var hotKeyRef: EventHotKeyRef?
    private var voiceWritebackRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private var flagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var lastCommandTap: TimeInterval = 0
    private var commandClean = false
    private var action: (() -> Void)?
    private var voiceWriteback: (() -> Void)?
    private var fn: ((Bool) -> Void)?
    private var fnDown = false

    func configure(enabled: Bool, action: @escaping () -> Void, voiceWriteback: @escaping () -> Void, fn: @escaping (Bool) -> Void) {
        unregister()
        guard enabled else { return }
        self.action = action
        self.voiceWriteback = voiceWriteback
        self.fn = fn
        Self.activeInstance = self
        registerOptionSpace()
        registerDoubleCommand()
    }

    func unregister() {
        if fnDown { fn?(false); fnDown = false }
        fn = nil
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let voiceWritebackRef {
            UnregisterEventHotKey(voiceWritebackRef)
            self.voiceWritebackRef = nil
        }
        if let eventHandler {
            RemoveEventHandler(eventHandler)
            self.eventHandler = nil
        }
        if let flagsMonitor {
            NSEvent.removeMonitor(flagsMonitor)
            self.flagsMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
    }

    private func registerOptionSpace() {
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let callback: EventHandlerUPP = { _, event, _ in
            guard let event else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == OSType(0x5049_5249) else { return OSStatus(eventNotHandledErr) }
            let id = identifier.id
            guard id == 1 || id == 2 else { return OSStatus(eventNotHandledErr) }
            Task { @MainActor in
                if id == 2 {
                    GlobalHotKey.activeInstance?.voiceWriteback?()
                } else {
                    GlobalHotKey.activeInstance?.action?()
                }
            }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &eventType, nil, &eventHandler)
        let hotKeyID = EventHotKeyID(signature: OSType(0x5049_5249), id: 1) // 'PIRI'
        RegisterEventHotKey(
            UInt32(kVK_Space),
            UInt32(optionKey),
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | shiftKey),
                            EventHotKeyID(signature: hotKeyID.signature, id: 2),
                            GetApplicationEventTarget(), 0, &voiceWritebackRef)
    }

    private func registerDoubleCommand() {
        let handleFlags: (NSEvent) -> Void = { [weak self] event in
            Task { @MainActor [weak self] in
                self?.processFlags(event)
            }
        }
        flagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: handleFlags)
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            handleFlags(event)
            return event
        }
    }

    private func processFlags(_ event: NSEvent) {
        if event.keyCode == 63 {
            let pressed = event.modifierFlags.contains(.function)
            if !pressed || event.modifierFlags.intersection([.control, .option, .shift, .command]).isEmpty {
                if pressed != fnDown { fnDown = pressed; fn?(pressed) }
            }
        }
        // Right Command (keyCode 54) double-tap, matching macOS Siri's classic shortcut.
        guard event.keyCode == 54 else {
            commandClean = false
            return
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags == .command {
            commandClean = true
        } else if flags.isEmpty, commandClean {
            commandClean = false
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastCommandTap < 0.34 {
                lastCommandTap = 0
                action?()
            } else {
                lastCommandTap = now
            }
        } else {
            commandClean = false
        }
    }
}

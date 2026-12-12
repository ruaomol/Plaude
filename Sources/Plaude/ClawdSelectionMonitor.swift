import PiKit
import AppKit
import JavaScriptCore
import Combine
import OrbSelection

/// The original Orb Cordis SelectionController owns lifecycle, dedupe and focus
/// restoration. Native ports supply the AX reader and Claude's floating toolbar.
@MainActor final class ClawdSelectionMonitor {
    private struct Selection {
        let id: UUID
        let owner: ClawdSelectionOwner
    }
    private let store: AppStore
    private let preferences: InterfacePreferences
    private let blocked: () -> Bool
    private let showCompanion: () -> Void
    private let observesSystemInput: Bool
    private var context: JSContext?
    private var policy: JSValue?
    private var output: FileHandle?
    private var buffer = Data()
    private var running = false
    private var toolbar: ClawdSelectionToolbar?
    private var panel: NSPanel? { toolbar?.window }
    private var selection: Selection?
    private var action: Selection?
    private var epoch = UUID()
    private var observer: NSObjectProtocol?
    private var changes: AnyCancellable?
    private var timers: [Int: Timer] = [:]
    private var timerCallbacks: [Int: JSValue] = [:]
    private var timerID = 0
    private var restoreOwner: ClawdSelectionOwner?
    private var restoreUntil = 0.0
    private var configurationQueued = false
    private let gestures = ClawdSelectionGestures()
    private var selectionIntent = ClawdSelectionIntent()
    private var selectionContext: ClawdSelectionOwner?
    private var configuredOwner: ClawdSelectionOwner?
    var contextLifetime: () -> String? = { nil }
    var onAttach: ((String) -> Void)?
    var onTranslate: ((String, String) -> Void)?
    var canBeginLasso: () -> Bool = { true }
    var onLasso: ((CGPoint,CGPoint,pid_t,Bool)->Void)? {
        didSet { gestures.onLasso = onLasso }
    }
    var onLassoCancel: (() -> Void)? {
        didSet { gestures.onCancel = onLassoCancel }
    }

    init(store: AppStore, preferences: InterfacePreferences, blocked: @escaping () -> Bool,
         observesSystemInput: Bool = true, showCompanion: @escaping () -> Void) {
        self.store = store; self.preferences = preferences; self.blocked = blocked; self.showCompanion = showCompanion
        self.observesSystemInput = observesSystemInput
        gestures.owner = { [weak self] in self?.currentOwner }
        gestures.canBeginLasso = { [weak self] in
            guard let self else { return false }
            return self.canReadSelection && self.canBeginLasso()
        }
        gestures.onTextPointer = { [weak self] type, event in
            self?.observeTextPointer(type, event)
        }
        makePolicy()
        if observesSystemInput {
            observer = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let pid = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
                    if pid != getpid() || self.panel?.childWindows?.contains(where: { $0.isVisible }) != true { self.dismiss() }
                    self.configure()
                }
            }
        }
        changes = store.objectWillChange.sink { [weak self] _ in
            self?.queueConfiguration()
        }
    }
    func queueConfiguration() {
        guard !configurationQueued else { return }
        configurationQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.configurationQueued = false; self.configure()
        }
    }
    func observeTextPointer(_ type: CGEventType, _ event: CGEvent) {
        guard configuredOwner == currentOwner else {
            selectionIntent.cancel(); selectionContext = nil; queueConfiguration()
            return
        }
        if type == .leftMouseDown {
            guard canReadSelection else { return }
            selectionContext = currentOwner
            selectionIntent.begin(at: event.location, dragRevision: NSPasteboard(name: .drag).changeCount)
        } else if type == .leftMouseUp {
            if canReadSelection, selectionContext == currentOwner {
                selectionIntent.end(at: event.location, now: ProcessInfo.processInfo.systemUptime)
            } else {
                selectionIntent.cancel(); selectionContext = nil
            }
        }
    }
    private var currentOwner: ClawdSelectionOwner {
        ClawdSelectionOwner(profile: store.profile, session: store.companionInputSessionID, callLifetime: contextLifetime())
    }
    private var selectionEnabled: Bool {
        preferences.companionSelectionEnabled && (preferences.desktopClawdEnabled || contextLifetime() != nil)
    }
    private var canReadSelection: Bool { selectionEnabled && !blocked() }
    func configure() {
        let isBlocked = blocked()
        let enabled = selectionEnabled && !isBlocked
        let owner = currentOwner
        let ownerChanged = configuredOwner.map { $0 != owner } == true
        configuredOwner = owner
        if ownerChanged {
            // The pinned AX reader sends release coordinates asynchronously.
            // Rotate its pipe and dedupe state at ownership handoffs so a
            // packet for the same point in an old call cannot be reused.
            policy?.invokeMethod("stop", withArguments: [])
            if running { stopReader() }
            epoch = UUID(); buffer = Data()
            makePolicy()
        }
        if observesSystemInput { gestures.configure(enabled: enabled) }
        if let selectionContext, !enabled || selectionContext != owner {
            selectionIntent.cancel(); self.selectionContext = nil
        }
        if let selection, !enabled || selection.owner != owner { dismiss() }
        policy?.invokeMethod("setSessionRunning", withArguments: [isBlocked])
        policy?.invokeMethod("sync", withArguments: [])
    }
    func requestAccess() {
        _ = dsh_macos_selection_prompt()
        // An explicit check also rearms a reader created before macOS applied
        // the grant. Use the upstream lifecycle so its poll and timers follow.
        policy?.invokeMethod("stop", withArguments: [])
        configure()
    }
    func stop() {
        gestures.stop()
        policy?.invokeMethod("stop", withArguments: [])
        stopReader(); selectionIntent.cancel(); selectionContext = nil; dismiss(immediate: true)
        timers.values.forEach { $0.invalidate() }; timers = [:]; timerCallbacks = [:]
    }
    func dismiss(immediate: Bool = false) {
        selection = nil
        toolbar?.hide(immediate: immediate)
        if running { dsh_macos_selection_set_toolbar_visible(0) }
    }
    private func startReader() -> Bool {
        guard observesSystemInput else { return false }
        guard !running else { return true }
        epoch = UUID(); let token = epoch
        _ = dsh_macos_selection_start(callback: nil, context: nil)
        let fd = dsh_macos_selection_read_fd()
        guard fd >= 0 else { return false }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true); output = handle; running = true
        handle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            DispatchQueue.main.async { guard let self, self.epoch == token else { return }; self.consumeNativeEvents(data) }
        }
        return true
    }
    private func stopReader() {
        epoch = UUID(); output?.readabilityHandler = nil
        if running { dsh_macos_selection_stop() }
        try? output?.close(); output = nil; buffer = Data(); running = false
    }
    func consumeNativeEvents(_ data: Data) {
        let token = epoch
        buffer.append(data)
        guard buffer.count <= 512 * 1024 else { buffer = Data(); return }
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
            guard var event = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            configure()
            guard epoch == token else { return }
            if event["type"] as? String == "key", panel?.childWindows?.contains(where: { $0.isKeyWindow }) == true { continue }
            if ["key", "dismiss"].contains(event["type"] as? String ?? "") { selectionIntent.cancel() }
            if event["type"] as? String == "selection" {
                let bounds = (event["bounds"] as? [String: Double]).flatMap { value -> CGRect? in
                    guard let x = value["x"], let y = value["y"], let width = value["width"], let height = value["height"] else { return nil }
                    return CGRect(x: x, y: y, width: width, height: height)
                }
                guard canReadSelection, selectionContext == currentOwner,
                      let pid = event["pid"] as? Int32, pid > 0, pid != getpid(), let text = event["text"] as? String,
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                guard let x = event["x"] as? Double, let y = event["y"] as? Double,
                      selectionIntent.matches(anchor: CGPoint(x: x, y: y), dragRevision: NSPasteboard(name: .drag).changeCount,
                        now: ProcessInfo.processInfo.systemUptime) else { continue }
                if !ClawdSelectionGeometry.usable(bounds) {
                    recoverGeometry(event, pid: pid, text: text, anchor: CGPoint(x: x, y: y)); continue
                }
                guard selectionIntent.accepts(anchor: CGPoint(x: x, y: y), bounds: bounds,
                    dragRevision: NSPasteboard(name: .drag).changeCount, now: ProcessInfo.processInfo.systemUptime) else { continue }
                event["text"] = text.count > 16000 ? String(text.prefix(16000)) + "\n[选文过长，仅保留前 16000 字]" : text
            }
            policy?.invokeMethod("onHelperEvent", withArguments: [event])
        }
    }
    private func recoverGeometry(_ event: [String: Any], pid: pid_t, text: String, anchor: CGPoint) {
        let token = epoch, gesture = selectionIntent.generation, owner = currentOwner
        Task { @MainActor [weak self] in
            let bounds = await Task.detached(priority: .userInitiated) {
                ClawdSelectionGeometry.textMarkerBounds(pid: pid, text: text, anchor: anchor)
            }.value
            guard let self, self.epoch == token, self.selectionIntent.generation == gesture, self.running,
                  self.canReadSelection, self.selectionContext == owner, self.currentOwner == owner,
                  let bounds, self.selectionIntent.accepts(anchor: anchor, bounds: bounds,
                    dragRevision: NSPasteboard(name: .drag).changeCount, now: ProcessInfo.processInfo.systemUptime) else { return }
            var recovered = event
            recovered["bounds"] = ["x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height]
            recovered["text"] = text.count > 16000 ? String(text.prefix(16000)) + "\n[选文过长，仅保留前 16000 字]" : text
            self.policy?.invokeMethod("onHelperEvent", withArguments: [recovered])
        }
    }
    private func makePolicy() {
        guard let context = JSContext() else { return }
        let source = PlaudeEdition.resourceRoot.appendingPathComponent(".build/ChatSurface/companion-selection.js")
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("ChatSurface/companion-selection.js")
        let file = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? source
        guard let script = try? String(contentsOf: file, encoding: .utf8) else { return }
        context.evaluateScript(script); guard context.exception == nil else { return }
        let ports = JSValue(newObjectIn: context)!
        func bind(_ name: String, _ block: Any) { ports.setValue(block, forProperty: name) }
        bind("enabled", { [weak self] () -> Bool in self?.selectionEnabled ?? false } as @convention(block) () -> Bool)
        bind("start", { [weak self] () -> Bool in self?.startReader() ?? false } as @convention(block) () -> Bool)
        bind("stop", { [weak self] in self?.stopReader() } as @convention(block) () -> Void)
        bind("ownPid", { Int(getpid()) } as @convention(block) () -> Int)
        bind("trusted", { dsh_macos_selection_trusted() != 0 } as @convention(block) () -> Bool)
        bind("now", { ProcessInfo.processInfo.systemUptime * 1000 } as @convention(block) () -> Double)
        bind("language", { [weak self] in self?.preferences.companionTranslationLanguage ?? "zh" } as @convention(block) () -> String)
        bind("setLanguage", { [weak self] (language: String) in if ["zh", "en"].contains(language) { self?.preferences.companionTranslationLanguage = language } } as @convention(block) (String) -> Void)
        bind("exclude", { (json: String) in json.withCString { dsh_macos_selection_exclude_pids($0) } } as @convention(block) (String) -> Void)
        bind("lastFront", { Int(dsh_macos_selection_last_front_pid()) } as @convention(block) () -> Int)
        bind("toolbarVisible", { (visible: Bool) in dsh_macos_selection_set_toolbar_visible(visible ? 1 : 0) } as @convention(block) (Bool) -> Void)
        bind("activate", { [weak self] (pid: Int) in
            guard let self, self.restoreOwner == self.currentOwner, ProcessInfo.processInfo.systemUptime < self.restoreUntil else { return }
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            if front == getpid() || front == pid_t(pid) { dsh_macos_selection_activate_pid(Int32(pid)) }
        } as @convention(block) (Int) -> Void)
        bind("show", { [weak self] (value: JSValue) in if let payload = value.toDictionary() as? [String: Any] { self?.show(payload) } } as @convention(block) (JSValue) -> Void)
        bind("hide", { [weak self] in self?.dismiss() } as @convention(block) () -> Void)
        bind("pointer", { [weak self] (x: Double, y: Double) in
            guard let self else { return }
            let point = ClawdOrbGeometry.fromQuartz(CGRect(x: x, y: y, width: 0, height: 0)).origin
            let inside = self.toolbar?.contains(point) == true
            if !inside { self.dismiss() }
        } as @convention(block) (Double, Double) -> Void)
        bind("attach", { [weak self] (text: String) in
            guard let self, self.validAction else { return }
            if let onAttach = self.onAttach { onAttach(text) }
            else { self.showCompanion(); self.store.companionInput.selection = text }
        } as @convention(block) (String) -> Void)
        bind("translate", { [weak self] (text: String, language: String) in
            guard let self, self.validAction else { return }
            // The existing desktop bubble can take focus. Call-local
            // translation stays in its current surface and needs no replay.
            if self.currentOwner.callLifetime == nil {
                self.restoreOwner = self.currentOwner; self.restoreUntil = ProcessInfo.processInfo.systemUptime + 0.5
            }
            if let onTranslate = self.onTranslate { onTranslate(text, language) }
            else {
                self.showCompanion(); self.store.translateCompanion(text, language: language)
            }
        } as @convention(block) (String, String) -> Void)
        bind("openExternal", { [weak self] (text: String) in
            guard let self, self.validAction, let url = URL(string: text), url.scheme == "https" else { return }
            NSWorkspace.shared.open(url)
        } as @convention(block) (String) -> Void)
        bind("timer", { [weak self] (callback: JSValue, milliseconds: Double, repeats: Bool) -> Int in
            guard let self, milliseconds.isFinite, milliseconds >= 0 else { return 0 }
            self.timerID += 1; let id = self.timerID
            self.timerCallbacks[id] = callback
            let timer = Timer(timeInterval: max(0.001, milliseconds / 1000), repeats: repeats) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let current = self.timerCallbacks[id] else { return }
                    if !repeats { self.timers.removeValue(forKey: id); self.timerCallbacks.removeValue(forKey: id) }
                    current.call(withArguments: [])
                }
            }
            self.timers[id] = timer; RunLoop.main.add(timer, forMode: .common); return id
        } as @convention(block) (JSValue, Double, Bool) -> Int)
        bind("clearTimer", { [weak self] (id: Int) in self?.timers.removeValue(forKey: id)?.invalidate(); self?.timerCallbacks.removeValue(forKey: id) } as @convention(block) (Int) -> Void)
        self.context = context
        policy = context.objectForKeyedSubscript("ClawdSelection")?.invokeMethod("createSelectionPolicy", withArguments: [ports])
    }
    private var validAction: Bool {
        guard let action else { return false }
        return canReadSelection && action.owner == currentOwner
    }
    private func perform(_ method: String, id: UUID) {
        guard let selection, selection.id == id, toolbar?.presented == true else { return }
        action = selection; defer { action = nil }
        guard validAction else { dismiss(); return }
        policy?.invokeMethod(method, withArguments: [])
    }
    private func show(_ payload: [String: Any]) {
        guard canReadSelection, let anchor = payload["bounds"] as? [String: Double] ?? {
            guard let x = payload["x"] as? Double, let y = payload["y"] as? Double else { return nil }
            return ["x": x, "y": y]
        }() else { return }
        let point = ClawdOrbGeometry.fromQuartz(CGRect(x: anchor["x"] ?? 0, y: anchor["y"] ?? 0, width: 0, height: 0)).origin
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? NSScreen.main else { return }
        restoreOwner = nil
        let selected = Selection(id: UUID(), owner: currentOwner)
        selection = selected
        if toolbar == nil {
            toolbar = ClawdSelectionToolbar(store: store, preferences: preferences) { [weak self] method, id in
                self?.perform(method, id: id)
            }
        }
        toolbar?.show(id: selected.id, anchor: anchor, screen: screen)
    }
    deinit {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        timers.values.forEach { $0.invalidate() }
        output?.readabilityHandler = nil; try? output?.close()
    }
}


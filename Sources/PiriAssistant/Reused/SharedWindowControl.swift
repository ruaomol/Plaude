import AppKit
import ApplicationServices
import Carbon
import CoreText
import OSLog

@MainActor
final class SharedWindowControl {
    enum ObservationMode: String {
        case automatic = "auto"
        case accessibility = "ax"
        case vision
    }

    struct Failure: LocalizedError {
        let message: String
        let requiresFreshObservation: Bool
        let needsVisualLabelLookup: Bool
        let unresolvedLabel: Bool
        fileprivate let windowMoved: Bool
        var errorDescription: String? { message }

        fileprivate init(message: String, requiresFreshObservation: Bool = false, windowMoved: Bool = false,
                         unresolvedLabel: Bool = false, needsVisualLabelLookup: Bool = false) {
            self.message = message
            self.requiresFreshObservation = requiresFreshObservation || windowMoved
            self.needsVisualLabelLookup = needsVisualLabelLookup
            self.unresolvedLabel = unresolvedLabel
            self.windowMoved = windowMoved
        }
    }

    struct Observation {
        let id: UUID
        let mode: ObservationMode
        let text: String
        let image: Data?
        let imageSize: CGSize?
        let applicationTarget: NativeAppControl.Target?
        let windowID: Int
        let processIdentifier: pid_t
        let readingText: String?
        let readingLines: [PiriWindowText.Frame.Line]
        let navigationText: [PiriWindowText.Frame.Line]
    }

    struct ActionReceipt {
        let text: String
        let sharedWindow: Bool
        let observationMode: ObservationMode
        let windowID: Int
        var pointerLocation: CGPoint? = nil
        var postedClickCount: Int = 0
        var fullyDispatched = true
        var reusedActivation = false
        var verified: CuetActionEvidence.Receipt? = nil
    }

    struct WindowOperationReceipt {
        let windowID: Int
        let bounds: CGRect
        let changed: Bool
    }

    struct WindowListing {
        let id: Int
        let appName: String
        let title: String
        let bounds: CGRect
        let focused: Bool
        let minimized: Bool
    }

    private struct ApplicationTarget {
        let id = UUID()
        let pid: pid_t
        let started: Date
        let bundleID: String
        var window: Int?
        var fixedWindow: Int?
        var navigation: Navigation?
    }

    private struct Navigation {
        let source: Int
        let previousTop: Int?
        let previousWindows: Set<Int>
        let dispatchedAt: TimeInterval
    }

    private enum Scope {
        case shared(UUID)
        case application(UUID)
    }

    private typealias Element = AgentDesktopAX.Element

    private struct Target {
        let id: UUID
        let owner: UUID
        let scope: Scope
        let window: Int
        let pid: pid_t
        let started: Date
        let bounds: CGRect
        let observedAt: TimeInterval
        let imageSize: CGSize?
        let imageBounds: CGRect?
        let elements: [String: Element]
        let scrollAreas: [CGRect]
        let visualText: [PiriWindowText.Frame.Line]
        let evidence: CuetActionEvidence.Snapshot
        let readFullVisualText: Bool
        let mode: ObservationMode
    }

    private struct WindowInfo: Sendable {
        let id: Int
        let bounds: CGRect
        let title: String?
    }

    private struct AccessibilitySnapshot {
        let elements: [String: Element]
        let lines: [String]
        let contentControls: Int
        var scrollAreas: [CGRect] = []

        static let empty = Self(elements: [:], lines: [], contentControls: 0)

        init(elements: [String: Element], lines: [String], contentControls: Int) {
            self.elements = elements
            self.lines = lines
            self.contentControls = contentControls
        }

        init(_ snapshot: AgentDesktopAX.Snapshot) {
            let rows = snapshot.elements.enumerated().map { (String($0.offset + 1), $0.element) }
            elements = Dictionary(uniqueKeysWithValues: rows)
            lines = rows.map { index, element in
                let action = [element.pressable ? "press" : nil, element.writable ? "set_text" : nil]
                    .compactMap { $0 }.joined(separator: " ")
                let state = element.states.isEmpty ? "" : " [\(element.states.joined(separator: ", "))]"
                let value = element.value.map { " value=\(String($0.prefix(110)))" } ?? ""
                return "[\(index)] \(element.role) \(element.label)\(value)\(state) \(action)"
            } + snapshot.context.map { "文本 \($0)" }
            contentControls = snapshot.contentControls
            scrollAreas = snapshot.scrollAreas
        }
    }

    private struct WindowImage {
        let data: Data?
        let size: CGSize
        let bounds: CGRect
        let text: PiriWindowText.Frame?
        let navigation: PiriWindowText.Frame?
    }

    private struct PointInput {
        let point: CGPoint
        let end: CGPoint?
    }

    private struct LastInputPoint: Equatable {
        let owner: UUID
        let pid: pid_t
        let started: Date
        let window: Int
        let bounds: CGRect
        let point: CGPoint
        var fromClick = false

        func matches(owner: UUID, pid: pid_t, started: Date, window: Int, bounds: CGRect) -> Bool {
            self.owner == owner && self.pid == pid && self.started == started
                && self.window == window && self.bounds == bounds
                && bounds.contains(point)
        }
    }

    private struct ForegroundOverlay {
        let window: NSWindow
        let ignoredMouseEvents: Bool
        let sharing: NSWindow.SharingType
    }

    private struct ForegroundLease {
        let id: UUID
        let overlays: [ForegroundOverlay]
    }

    private var application: ApplicationTarget?
    private var target: Target?
    private var lastInputPoint: LastInputPoint?
    private var observationID = UUID()
    private var observationOwner: UUID?
    private var delivering = false
    private var clickLedger = DesktopClickLedger()
    private var inputHistory: [UUID: CuetInputLedger] = [:]
    private var foregroundLease: ForegroundLease?
    private let accessibility = AgentDesktopAX()
    private static var physicalInputBusy = false
    private static let logger = Logger(subsystem: "local.piri.assistant", category: "desktop-control")

    var selectedBundleID: String? { application?.bundleID }
    var selectedApplication: NSRunningApplication? {
        guard let application else { return nil }
        return try? running(pid: application.pid, started: application.started)
    }

    func clearObservation(owner: UUID? = nil) {
        if let owner, observationOwner != owner { return }
        restoreForegroundOverlays()
        observationID = UUID()
        observationOwner = nil
        target = nil
    }

    func clearTurn(owner: UUID) {
        clickLedger.clear(owner)
        inputHistory[owner] = nil
        clearObservation(owner: owner)
        if lastInputPoint?.owner == owner { lastInputPoint = nil }
    }

    func observationID(for owner: UUID) -> UUID? {
        target?.owner == owner ? target?.id : nil
    }

    func observedProcessID(for owner: UUID) -> pid_t? {
        guard let target, target.owner == owner else { return nil }
        return target.pid
    }

    func evidence(for owner: UUID) -> CuetActionEvidence.Snapshot? {
        guard let target, target.owner == owner else { return nil }
        return target.evidence
    }

    func observedWindowID(for owner: UUID) -> Int? {
        target?.owner == owner ? target?.window : nil
    }

    func clear() {
        clearObservation()
        lastInputPoint = nil
        application = nil
    }

    func select(_ app: NSRunningApplication) throws {
        guard let started = app.desktopProcessStart, let bundleID = app.bundleIdentifier, !app.isTerminated else {
            throw Failure(message: "无法确认该应用的运行进程。")
        }
        if application?.pid == app.processIdentifier, application?.started == started, application?.bundleID == bundleID { return }
        clearObservation()
        lastInputPoint = nil
        application = ApplicationTarget(pid: app.processIdentifier, started: started, bundleID: bundleID)
    }

    func selectCurrentWindow(in app: NSRunningApplication) throws {
        try select(app)
        clearObservation()
        lastInputPoint = nil
        application?.window = nil
        application?.fixedWindow = nil
        application?.navigation = nil
    }

    func pinWindow(_ element: AXUIElement, in app: NSRunningApplication) throws -> Int {
        try select(app)
        let windows = applicationWindows(pid: app.processIdentifier).filter { window in
            guard let candidate = Self.axWindow(pid: app.processIdentifier, bounds: window.bounds,
                                                title: window.title) else { return false }
            return CFEqual(candidate, element)
        }
        guard windows.count == 1, let window = windows.first else {
            throw Failure(message: "无法唯一确认原窗口。")
        }
        if lastInputPoint?.window != window.id { lastInputPoint = nil }
        application?.window = window.id
        application?.fixedWindow = window.id
        return window.id
    }

    func listWindows(app: String?, valid: @escaping () -> Bool) async throws -> [WindowListing] {
        if let app {
            return try await accessibility.windows(app: app, valid: valid)
                .filter { $0.pid != ProcessInfo.processInfo.processIdentifier }
                .map { WindowListing(id: $0.id, appName: $0.appName, title: $0.title, bounds: $0.bounds,
                                     focused: $0.focused, minimized: $0.minimized) }
        }
        // The global AX inventory can time out when Piri's accessory window
        // is frontmost. WindowServer can list visible windows without it.
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        let windows = visibleWindows()
        let foregroundPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && !$0.isHidden
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            .flatMap { running in
                let entries = applicationWindows(pid: running.processIdentifier, from: windows)
                return entries.map { window in
                    WindowListing(id: window.id, appName: running.localizedName ?? running.bundleIdentifier ?? "",
                                  title: window.title ?? "", bounds: window.bounds,
                                  focused: running.processIdentifier == foregroundPID && window.id == entries.first?.id,
                                  minimized: false)
                }
            }
    }

    func pinWindow(id: Int, in app: NSRunningApplication, fixed: Bool = true) throws {
        try select(app)
        guard windowInfo(id: id, pid: app.processIdentifier) != nil else {
            throw Failure(message: "该窗口编号不属于当前应用的可见窗口。")
        }
        if lastInputPoint?.window != id { lastInputPoint = nil }
        application?.window = id
        application?.fixedWindow = fixed ? id : nil
        application?.navigation = nil
    }

    func manageWindow(_ operation: NativeAppControl.WindowOperation, of app: NSRunningApplication,
                      windowID: Int? = nil, valid: @escaping () -> Bool) async throws -> WindowOperationReceipt {
        guard AXIsProcessTrusted() else { throw Failure(message: "请在系统设置中允许 Plaude 使用辅助功能。") }
        guard !delivering else { throw Failure(message: "请等上一项桌面操作完成。") }
        try select(app)
        guard let selected = application else { throw Failure(message: "无法确认目标应用。") }
        clearObservation()
        lastInputPoint = nil
        delivering = true
        defer { delivering = false }

        let pid = selected.pid
        func currentTurn() -> Bool {
            !Task.isCancelled && valid() && application?.id == selected.id
                && !app.isTerminated && app.desktopProcessStart == selected.started
        }
        func inventory() async throws -> [AgentDesktopAX.Window] {
            try await accessibility.windows(app: selected.bundleID, valid: currentTurn).filter { $0.pid == pid }
        }
        func choose(from windows: [AgentDesktopAX.Window]) throws -> AgentDesktopAX.Window? {
            let candidates = windows.filter { $0.accessible && ($0.visible || $0.minimized) }
            if let windowID { return candidates.first { $0.id == windowID } }
            let preferred = candidates.filter {
                operation == .restore ? $0.minimized : !$0.minimized
            }
            let eligible = preferred.isEmpty ? candidates : preferred
            if eligible.count <= 1 { return eligible.first }
            let focused = eligible.filter(\.focused)
            if focused.count == 1 && operation != .restore { return focused.first }
            throw Failure(message: "该应用有多个符合条件的窗口，请指定窗口编号。")
        }

        let launchDeadline = ContinuousClock.now + .seconds(2)
        var window = try await choose(from: inventory())
        while window == nil && ContinuousClock.now < launchDeadline {
            try await Task.sleep(for: .milliseconds(65))
            window = try await choose(from: inventory())
        }
        guard currentTurn() else { throw CancellationError() }
        guard let original = window else { throw Failure(message: "未找到指定应用的可操作窗口。") }
        application?.window = original.id
        application?.navigation = nil

        func dispatch(_ action: AgentDesktopAX.WindowAction) async throws {
            do {
                try await accessibility.perform(action, on: original, app: selected.bundleID, valid: currentTurn)
            } catch {
                // Native delivery may already have happened. Only the actual
                // window readback can advance the sequence; don't replay it.
                guard currentTurn() else { throw CancellationError() }
            }
        }

        func applyGeometry(_ action: AgentDesktopAX.WindowAction, matching: (CGRect) -> Bool) async throws -> CGRect {
            guard currentTurn() else { throw CancellationError() }
            guard windowInfo(id: original.id, pid: pid) != nil else {
                throw Failure(message: "目标窗口当前不可见。")
            }
            try await dispatch(action)
            let deadline = ContinuousClock.now + .milliseconds(450)
            repeat {
                guard currentTurn() else { throw CancellationError() }
                if let actual = windowInfo(id: original.id, pid: pid)?.bounds, matching(actual) { return actual }
                try await Task.sleep(for: .milliseconds(30))
            } while ContinuousClock.now < deadline
            throw Failure(message: "未核实到目标窗口的位置或尺寸已达到要求。")
        }

        if operation == .minimize || operation == .restore {
            let minimized = operation == .minimize
            if original.minimized == minimized {
                return WindowOperationReceipt(windowID: original.id, bounds: original.bounds, changed: false)
            }
            try await dispatch(minimized ? .minimize : .restore)
            let deadline = ContinuousClock.now + .seconds(1)
            repeat {
                if let refreshed = try await inventory().first(where: {
                    $0.id == original.id && $0.processInstance == original.processInstance && $0.minimized == minimized
                }) {
                    Self.logger.info("window state app=\(selected.bundleID, privacy: .public) id=\(original.id) minimized=\(minimized)")
                    return WindowOperationReceipt(windowID: refreshed.id, bounds: refreshed.bounds, changed: true)
                }
                try await Task.sleep(for: .milliseconds(65))
            } while ContinuousClock.now < deadline
            throw Failure(message: "未核实到同一窗口的最小化状态已改变。")
        }

        guard let initial = windowInfo(id: original.id, pid: pid)?.bounds, !original.minimized else {
            throw Failure(message: "先恢复已最小化的窗口，再调整位置或大小。")
        }
        var frame = initial
        switch operation {
        case .maximize:
            guard let area = Self.workArea(for: initial) else {
                throw Failure(message: "无法确认目标窗口所在显示器的可用区域。")
            }
            if !Self.samePosition(frame, area) {
                frame = try await applyGeometry(.move(area.origin)) { Self.samePosition($0, area) }
                if !Self.sameSize(frame, area) {
                    // WindowServer can publish the new origin before the app
                    // finishes processing the move and will accept AXSize.
                    try await Task.sleep(for: .milliseconds(350))
                    guard currentTurn() else { throw CancellationError() }
                    guard let settled = windowInfo(id: original.id, pid: pid)?.bounds,
                          Self.samePosition(settled, area) else {
                        throw Failure(message: "调整尺寸前，目标窗口的位置已变化。")
                    }
                    frame = settled
                }
            }
            if !Self.sameSize(frame, area) {
                frame = try await applyGeometry(.resize(area.size)) { Self.sameSize($0, area) && Self.samePosition($0, area) }
            }
        case .resize(let width, let height):
            let target = CGRect(origin: .zero, size: CGSize(width: width, height: height))
            if !Self.sameSize(frame, target) {
                frame = try await applyGeometry(.resize(target.size)) { Self.sameSize($0, target) }
            }
        case .move(let x, let y):
            let target = CGRect(origin: CGPoint(x: x, y: y), size: .zero)
            if !Self.samePosition(frame, target) {
                frame = try await applyGeometry(.move(target.origin)) { Self.samePosition($0, target) }
            }
        case .minimize, .restore:
            break
        }
        guard currentTurn() else { throw CancellationError() }
        Self.logger.info("window geometry app=\(selected.bundleID, privacy: .public) id=\(original.id) before=\(Int(initial.width))x\(Int(initial.height)) after=\(Int(frame.width))x\(Int(frame.height)) origin=\(Int(frame.minX)),\(Int(frame.minY))")
        return WindowOperationReceipt(windowID: original.id, bounds: frame, changed: initial != frame)
    }

    private static func workArea(for bounds: CGRect) -> CGRect? {
        let screen = NSScreen.screens.max {
            let a = PiriGestureGeometry.quartz($0.frame).intersection(bounds)
            let b = PiriGestureGeometry.quartz($1.frame).intersection(bounds)
            return a.width * a.height < b.width * b.height
        }
        guard let screen, PiriGestureGeometry.quartz(screen.frame).intersects(bounds) else { return nil }
        return PiriGestureGeometry.quartz(screen.visibleFrame).integral
    }

    private static func samePosition(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) <= 2 && abs(lhs.minY - rhs.minY) <= 2
    }

    private static func sameSize(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.width - rhs.width) <= 2 && abs(lhs.height - rhs.height) <= 2
    }

    func observe(
        _ share: ScreenShare,
        owner: UUID,
        sharedWindow: Bool = false,
        vision: Bool = false,
        mode: ObservationMode? = nil,
        includeImages: Bool = true,
        waitForWindow: Bool = false,
        readText: Bool = false,
        readNavigation: Bool = false,
        allowIdentityOnly: Bool = false,
        includeMenus: Bool = true,
        preferControls: Bool = false,
        requiredWindowID requestedWindowID: Int? = nil,
        valid: @escaping () -> Bool
    ) async throws -> Observation {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard !delivering else { throw Failure(message: "先等当前桌面输入结束，再读取新窗口画面。") }
        let requiredWindowID = requestedWindowID ?? (sharedWindow ? nil : application?.fixedWindow)
        // Mirror Claudex orb_computer.py: preserve lastInputPoint across a follow-up
        // observation ONLY when the new frame binds the exact same window and bounds.
        let previousLastInputPoint = lastInputPoint
        lastInputPoint = nil
        clearObservation()
        observationOwner = owner
        let requestedMode = mode ?? (vision ? .vision : .automatic)
        let observationMode: ObservationMode = requestedMode == .vision && !includeImages ? .automatic : requestedMode
        let visionOnly = observationMode == .vision
        let accessibilityOnly = observationMode == .accessibility
        if accessibilityOnly, readText {
            throw Failure(message: "窗口画面文字识别需要自动或画面模式。")
        }
        let id = observationID
        let began = ProcessInfo.processInfo.systemUptime
        let deadline = began + (waitForWindow ? 2.5 : 1.5)
        let scope: Scope
        let app: NSRunningApplication
        var window: WindowInfo
        var followedWindow = false
        if !sharedWindow, let selected = application {
            scope = .application(selected.id)
            app = try running(pid: selected.pid, started: selected.started)
            if let requiredWindowID {
                guard selected.window == requiredWindowID,
                      let original = windowInfo(id: requiredWindowID, pid: selected.pid) else {
                    throw Failure(message: "指定的原窗口已关闭或切换，无法继续观察该窗口。")
                }
                window = original
            } else {
                window = try await findWindow(selected, deadline: waitForWindow ? deadline : began) {
                    valid() && self.observationID == id
                }
                followedWindow = selected.navigation.map { $0.source != window.id } == true
            }
        } else {
            guard share.sharing, let selection = share.source, selection.kind == "window",
                  selection.pid > 0, selection.windowID > 0,
                  requiredWindowID == nil || requiredWindowID == selection.windowID,
                  let selectedApp = NSRunningApplication(processIdentifier: pid_t(selection.pid)),
                  !selectedApp.isTerminated,
                  let selectedWindow = windowInfo(id: selection.windowID, pid: selectedApp.processIdentifier) else {
                throw Failure(message: "请指定要操作的已运行应用，或选择要操作的单个共享窗口。")
            }
            scope = .shared(share.generation)
            app = selectedApp
            window = selectedWindow
        }
        guard valid(), observationID == id, let started = app.desktopProcessStart else {
            throw Failure(message: "此次窗口观察已过期。")
        }

        let pid = app.processIdentifier
        let applicationTarget = NativeAppControl.target(for: app)
        let readText = readText || !preferControls && !includeImages && !accessibilityOnly && !allowIdentityOnly
            && (!readNavigation || requestedMode == .vision)
        let requiresCapture = visionOnly || readText || readNavigation
        let expectedImage = includeImages && !accessibilityOnly && (visionOnly || readNavigation || readText)
        while true {
            try Task.checkCancellation()
            let observing = window
            let axStarted = ProcessInfo.processInfo.systemUptime
            async let requiredCapture = requiresCapture ? capture(
                window: observing, pid: pid, started: started, returnImage: expectedImage,
                readText: readText,
                readNavigation: readNavigation
            ) : nil
            let snapshot: AccessibilitySnapshot
            var accessibilityError: String?
            if visionOnly && (includeImages || readNavigation)
                || allowIdentityOnly && !includeImages && !readText {
                snapshot = .empty
            } else if !AXIsProcessTrusted() {
                snapshot = .empty
                accessibilityError = "Plaude 尚未获准使用辅助功能。"
            } else {
                do {
                    let result = try await accessibility.observe(
                        pid: pid, windowID: observing.id, app: app.bundleIdentifier ?? app.localizedName ?? "",
                        windowBounds: observing.bounds,
                        includeMenu: includeMenus && !readNavigation
                    ) {
                        valid() && self.observationID == id &&
                            self.windowInfo(id: observing.id, pid: pid)?.bounds == observing.bounds
                    }
                    snapshot = AccessibilitySnapshot(result)
                } catch {
                    try Task.checkCancellation()
                    snapshot = .empty
                    accessibilityError = error.localizedDescription
                }
            }
            guard valid(), observationID == id else { throw Failure(message: "此次窗口观察已过期。") }
            let axElapsed = ProcessInfo.processInfo.systemUptime - axStarted
            var image: WindowImage?
            var captureError: String?
            var denied = false
            let sparseAXImage = !accessibilityOnly && (preferControls
                ? snapshot.contentControls == 0 : includeImages && snapshot.contentControls < 8)
            if requiresCapture || sparseAXImage {
                do {
                    if requiresCapture {
                        image = try await requiredCapture
                    } else {
                        image = try await capture(window: observing, pid: pid, started: started, returnImage: includeImages,
                                                  readText: !includeImages, readNavigation: false)
                    }
                } catch {
                    try Task.checkCancellation()
                    denied = ClaudexDesktopClient.isCaptureDenied(error)
                    captureError = denied ? "Plaude 尚未获准录制屏幕。" : error.localizedDescription
                }
            }
            guard valid(), observationID == id else { throw Failure(message: "此次窗口观察已过期。") }
            let observationUnavailable = !allowIdentityOnly && image?.data == nil
                && image?.navigation?.hasText != true
                && image?.text?.hasText != true
                && (visionOnly && includeImages || snapshot.lines.isEmpty)
            if case .application(let selectedID) = scope, let selected = application, selected.id == selectedID {
                if requiredWindowID == nil, let next = navigatedWindow(selected), next.id != window.id {
                    guard ProcessInfo.processInfo.systemUptime < deadline else {
                        throw Failure(message: "应用在取景期间切换了窗口，请先重新观察。")
                    }
                    window = next
                    followedWindow = true
                    continue
                }
                if observationUnavailable, (waitForWindow || followedWindow),
                   ProcessInfo.processInfo.systemUptime < deadline,
                   !denied, (!visionOnly && AXIsProcessTrusted() || requiresCapture || sparseAXImage) {
                    // AppKit can expose the final AX bounds while its new
                    // window is still animating through intermediate CG bounds.
                    try await Task.sleep(for: .milliseconds(25))
                    guard valid(), observationID == id else { throw Failure(message: "此次窗口观察已过期。") }
                    if let current = windowInfo(id: window.id, pid: pid) {
                        window = current
                    } else if requiredWindowID != nil {
                        throw Failure(message: "取景时指定的原窗口已关闭或切换。")
                    } else {
                        window = try await findWindow(selected, deadline: deadline) {
                            valid() && self.observationID == id
                        }
                    }
                    continue
                }
                application?.window = window.id
            }
            let finished = ProcessInfo.processInfo.systemUptime
            let coordinateFrame = image
            let labels = snapshot.elements.values.map {
                "\($0.role)|\($0.label)|\($0.states.joined(separator: ","))"
            } + snapshot.lines.filter { $0.hasPrefix("文本 ") }
            let values = snapshot.elements.values.compactMap { item -> Int? in
                guard item.writable, let value = item.value else { return nil }
                return [item.role, item.label, value].hashValue
            }
            // A scroll may move the same set of controls. Include relative
            // positions, OCR anchors and the already encoded image if present.
            let locations = snapshot.elements.values.compactMap { item -> Int? in
                guard let box = item.bounds else { return nil }
                return [item.role.hashValue, Int((box.midX - window.bounds.minX) / 4),
                        Int((box.midY - window.bounds.minY) / 4)].hashValue
            }
            let textLines = (image?.text ?? image?.navigation)?.lines ?? []
            let anchors = textLines.map { [$0.text.hashValue, $0.x, $0.y].hashValue }
            let viewport = locations.isEmpty && image == nil ? nil :
                [locations.sorted().hashValue, anchors.hashValue, image?.data?.hashValue ?? 0].hashValue
            let current = Target(
                id: id, owner: owner, scope: scope, window: window.id, pid: pid,
                started: started, bounds: window.bounds, observedAt: finished,
                imageSize: coordinateFrame?.size, imageBounds: coordinateFrame?.bounds, elements: snapshot.elements, scrollAreas: snapshot.scrollAreas,
                visualText: textLines,
                evidence: .init(process: pid, window: window.id, controls: labels, values: values, viewport: viewport),
                readFullVisualText: image?.text != nil,
                mode: observationMode
            )
            do {
                _ = try verify(current, share: share)
            } catch let error as Failure where error.windowMoved &&
                ProcessInfo.processInfo.systemUptime < deadline {
                // Geometry can change in the final verification itself. Read
                // a fresh frame within the same window and launch budget.
                try await Task.sleep(for: .milliseconds(25))
                guard valid(), observationID == id else { throw Failure(message: "此次窗口观察已过期。") }
                guard let next = windowInfo(id: window.id, pid: pid) else { throw error }
                window = next
                continue
            }
            if observationUnavailable {
                Self.logger.info("observation unavailable app=\(app.bundleIdentifier ?? "", privacy: .public) window=\(window.id) mode=\(observationMode.rawValue, privacy: .public) ax=\(accessibilityError ?? "empty", privacy: .private) capture=\(captureError ?? "empty", privacy: .private)")
                if accessibilityOnly {
                    throw Failure(message: (accessibilityError ?? "当前窗口没有可读取的辅助功能控件。") + "可改用自动或画面模式。")
                }
                throw Failure(message: captureError ?? image?.text?.summary ?? accessibilityError ?? "该窗口当前没有可读取的控件或画面。")
            }
            if followedWindow { application?.navigation = nil }
            target = current
            if let previousLastInputPoint,
               previousLastInputPoint.matches(owner: owner, pid: pid, started: started,
                                              window: window.id, bounds: window.bounds) {
                lastInputPoint = previousLastInputPoint
            }
            let appName = applicationTarget?.name ?? app.localizedName ?? app.bundleIdentifier ?? ""
            let title = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? appName
            let controls = snapshot.lines.isEmpty ? "当前没有可用的辅助功能控件索引。" : snapshot.lines.joined(separator: "\n")
            let geometry: String
            if let frame = coordinateFrame {
                let dimensions = "\(Int(frame.size.width))×\(Int(frame.size.height)) 像素"
                geometry = frame.data != nil
                    ? "截图 \(dimensions)，坐标以截图左上角为原点，网格间距 200×100。"
                    : "窗口画面 \(dimensions)，识别坐标以画面左上角为原点。"
            } else {
                geometry = "当前观察仅提供控件索引。"
            }
            let fallback = !snapshot.lines.isEmpty && captureError != nil
                ? (readNavigation || readText ? "\n已返回原生控件，未能补充画面文字。" : "")
                : captureError.map { "\n\($0)" } ?? ""
            let navigation = followedWindow ? "该应用已在操作后切到另一个窗口。\n" : ""
            let windowText = (image?.text ?? image?.navigation).map { "\n\($0.summary)" } ?? ""
            let readingText: String?
            if case .text(let text) = image?.text?.recognition {
                readingText = text
            } else {
                let native = snapshot.lines.filter { $0.hasPrefix("文本 ") }.map { String($0.dropFirst(3)) }
                readingText = native.isEmpty ? nil : native.joined(separator: "\n")
            }
            let resultMode: ObservationMode = if image?.data != nil {
                .vision
            } else if !accessibilityOnly,
                      image?.text?.hasText == true || image?.navigation?.hasText == true {
                .automatic
            } else {
                observationMode
            }
            Self.logger.info("observation app=\(app.bundleIdentifier ?? "", privacy: .public) window=\(window.id) followed=\(followedWindow) ax_ms=\(Int(axElapsed * 1000)) total_ms=\(Int((finished - began) * 1000)) image=\(image?.data != nil)")
            return Observation(
                id: id,
                mode: resultMode,
                text: "\(navigation)当前窗口「\(title)」 · \(appName) · window \(window.id)\nobservation: \(id.uuidString)\nmode: \(resultMode.rawValue)\n\(geometry)\n\(controls)\(fallback)\(windowText)",
                image: image?.data,
                imageSize: coordinateFrame?.size,
                applicationTarget: applicationTarget,
                windowID: window.id,
                processIdentifier: pid,
                readingText: readingText,
                readingLines: image?.text?.lines ?? [],
                navigationText: readNavigation ? Self.navigationLines(snapshot, in: image) : []
            )
        }
    }

    private static func navigationLines(_ snapshot: AccessibilitySnapshot, in image: WindowImage?) -> [PiriWindowText.Frame.Line] {
        guard let image else { return [] }
        let native: [PiriWindowText.Frame.Line] = snapshot.elements.values.compactMap { element in
            guard element.pressable, !element.label.isEmpty, let bounds = element.bounds,
                  image.bounds.contains(CGPoint(x: bounds.midX, y: bounds.midY)) else { return nil }
            let x = Int((bounds.midX - image.bounds.minX) * image.size.width / image.bounds.width)
            let y = Int((bounds.midY - image.bounds.minY) * image.size.height / image.bounds.height)
            return .init(x: x, y: y, text: element.label)
        }
        let visual = image.navigation?.lines ?? []
        return native + visual.filter { line in
            !native.contains { $0.text == line.text && abs($0.x - line.x) < 30 && abs($0.y - line.y) < 28 }
        }
    }

    func directControl(_ intent: PiriDesktopClickIntent, observation: Observation, owner: UUID,
                       region: CGRect?) -> PiriDesktopClickIntent.Candidate? {
        guard let target, target.owner == owner, target.id == observation.id,
              target.pid == observation.processIdentifier, target.window == observation.windowID,
              target.elements.count < 100 else { return nil }
        return intent.resolve(target.elements.compactMap { id, item in
            guard item.pressable, let bounds = item.bounds, target.bounds.contains(bounds) else { return nil }
            return .init(id: id, label: item.label, bounds: bounds)
        }, region: region)
    }

    func perform(
        _ requestedArguments: [String: Any],
        share: ScreenShare,
        owner: UUID,
        sharedAllowed: @escaping () -> Bool,
        clickCount: Int = 1,
        valid: @escaping () -> Bool
    ) async throws -> ActionReceipt {
        var arguments = requestedArguments
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        guard var kind = arguments["kind"] as? String else { throw Failure(message: "需要指定窗口操作类型。") }
        guard let target, target.owner == owner else {
            throw Failure(message: "请先在本轮观察要操作的窗口，再使用该画面的控件或坐标。", requiresFreshObservation: true)
        }
        if let token = arguments["observation"],
           (token as? String).flatMap({ UUID(uuidString: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }) != target.id {
            throw Failure(message: "这个编号已经失效。读取最新窗口回执后，直接使用当前控件或坐标，可省略 observation。",
                          requiresFreshObservation: true)
        }
        let sharedWindow: Bool
        if case .shared = target.scope { sharedWindow = true } else { sharedWindow = false }
        func allowed() -> Bool {
            guard valid(), self.target?.id == target.id else { return false }
            let matchesShare = share.sharing && share.source?.windowID == target.window
                && share.source?.pid == Int(target.pid)
            return (!sharedWindow && !matchesShare) || sharedAllowed()
        }
        guard allowed() else { throw Failure(message: "当前窗口的操控已暂停或过期。") }
        guard !delivering else { throw Failure(message: "桌面正在执行上一项操作。") }
        // AX and Quartz check their own services. A Quartz-only operation
        // still goes through foreground, hit testing and post-event preflight.
        let trustedAX = AXIsProcessTrusted()
        let app: NSRunningApplication
        do {
            app = try verify(target, share: share)
        } catch let failure as Failure {
            if failure.requiresFreshObservation {
                clearObservation()
                lastInputPoint = nil
            }
            throw failure
        }
        if case .application = target.scope, let selected = application,
           let next = navigatedWindow(selected), next.id != target.window {
            clearObservation()
            lastInputPoint = nil
            throw Failure(message: "上一步已使应用切到另一个窗口，未向旧窗口发送输入。请先观察新窗口。",
                          requiresFreshObservation: true)
        }
        let began = ProcessInfo.processInfo.systemUptime
        delivering = true
        var shouldClearObservation = false
        defer {
            delivering = false
            // Mirror Claudex delivery='not_delivered': only invalidate a valid
            // observation when input was actually dispatched or the target moved.
            if shouldClearObservation, self.target?.id == target.id { clearObservation() }
            let elapsed = ProcessInfo.processInfo.systemUptime - began
            Self.logger.info("action app=\(app.bundleIdentifier ?? "", privacy: .public) window=\(target.window) kind=\(kind, privacy: .public) cleared=\(shouldClearObservation) total_ms=\(Int(elapsed * 1000))")
        }

        do {
            if let label = arguments["label"] as? String, ["press", "click", "right_click", "type", "set_text", "scroll"].contains(kind) {
                guard arguments["element"] == nil, arguments["x"] == nil, arguments["y"] == nil else {
                    throw Failure(message: "按标签查找时只提供 label。")
                }
                let key = PiriWindowText.Frame.matchingKey(label)
                let visualLookupAllowed = kind != "set_text" && target.mode != .accessibility
                let candidates = target.elements.filter {
                    guard !key.isEmpty, PiriWindowText.Frame.matchingKey($0.value.label) == key else { return false }
                    switch kind {
                    case "press": return $0.value.pressable
                    case "set_text": return $0.value.writable
                    default: return $0.value.bounds.map { $0.intersects(target.bounds) } == true
                    }
                }
                let visualMatches = !key.isEmpty && candidates.isEmpty && visualLookupAllowed
                    ? target.visualText.filter { PiriWindowText.Frame.matchingKey($0.text) == key } : []
                if candidates.count == 1, let match = candidates.first {
                    arguments["element"] = match.key
                } else if visualMatches.count == 1, let anchor = visualMatches.first {
                    arguments["x"] = Double(anchor.x)
                    arguments["y"] = Double(anchor.y)
                    if kind == "press" { kind = "click" }
                } else {
                    throw Failure(message: "当前画面未找到唯一匹配的标签。请重新观察或使用当前画面上的明确控件。",
                                  unresolvedLabel: true, needsVisualLabelLookup: !key.isEmpty && candidates.isEmpty && visualLookupAllowed
                                    && visualMatches.isEmpty && !target.readFullVisualText)
                }
            }
            let index = arguments["element"] as? String
            let element = index.flatMap { target.elements[$0] }
            if index != nil, element == nil {
                throw Failure(message: "该控件索引已失效，请重新观察。", requiresFreshObservation: true)
            }
            let text = arguments["text"] as? String
            let submit = arguments["submit"] as? Bool == true
            let replace = arguments["replace"] as? Bool == true
            func clickTarget(_ point: CGPoint?, element: Element?) -> DesktopClickLedger.Target {
                // Resolve coordinate and AX inputs to the same visible button when possible.
                let resolved = element ?? point.flatMap { point in
                    target.elements.values.filter { ($0.pressable || $0.writable) && $0.bounds?.contains(point) == true }
                        .min { left, right in
                            let l = left.bounds ?? .zero, r = right.bounds ?? .zero
                            return l.width * l.height < r.width * r.height
                        }
                }
                var raw = resolved?.label ?? requestedArguments["label"] as? String ?? ""
                var rect = resolved?.bounds
                // OCR rectangles use pixels in this observation, AX uses
                // global points. Normalize both to window-relative points.
                if resolved == nil, let point, let size = target.imageSize, let image = target.imageBounds,
                   !image.isEmpty, size.width > 0, size.height > 0 {
                    let sx = image.width / size.width, sy = image.height / size.height
                    let pixel = CGPoint(x: (point.x - image.minX) / sx, y: (point.y - image.minY) / sy)
                    let lines = target.visualText.filter { $0.bounds.contains(pixel) }
                    if lines.count == 1, let line = lines.first {
                        raw = line.text
                        rect = CGRect(x: image.minX + line.bounds.minX * sx, y: image.minY + line.bounds.minY * sy,
                                      width: line.bounds.width * sx, height: line.bounds.height * sy)
                    }
                }
                let label = PiriWindowText.Frame.matchingKey(raw)
                let origin = target.bounds.origin
                let position = rect.map { CGPoint(x: $0.midX, y: $0.midY) } ?? point
                let unique = !label.isEmpty && (resolved != nil
                    ? target.elements.values.lazy.filter { PiriWindowText.Frame.matchingKey($0.label) == label }.prefix(2).count == 1
                    : target.visualText.lazy.filter { PiriWindowText.Frame.matchingKey($0.text) == label }.prefix(2).count == 1)
                return .init(process: target.pid, started: target.started, window: target.window,
                             label: label.isEmpty ? nil : label,
                             point: position.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) },
                             bounds: rect?.offsetBy(dx: -origin.x, dy: -origin.y),
                             secondary: kind == "right_click", unique: unique, scene: target.evidence.content)
            }
            func reused(_ activation: DesktopClickLedger.Target) -> ActionReceipt? {
                guard let sent = clickLedger.prior(activation, owner: owner) else { return nil }
                let text = sent ? "已发送过这个控件的点击，本轮没有再次点击。请查看当前界面确认结果。"
                    : "这个控件的上次点击可能已送达，本轮没有再次点击。请先查看实际状态。"
                return ActionReceipt(text: text, sharedWindow: sharedWindow, observationMode: target.mode,
                                     windowID: target.window, fullyDispatched: sent, reusedActivation: true)
            }
            func repeated(_ action: CuetInputLedger.Action, at hit: DesktopClickLedger.Target) -> ActionReceipt? {
                guard let sent = inputHistory[owner]?.prior(action, at: hit, frame: target.evidence) else { return nil }
                let text: String
                switch action {
                case .write: text = "该输入框本轮已尝试写入相同文字，已保留原内容，未重复输入或提交。"
                case .scroll: text = "同一区域的滚动没有可确认的进展。请核对边界或目标内容区。"
                case .submit: text = "上一次提交尚无新的结果，未重复按回车。"
                }
                return .init(text: text, sharedWindow: sharedWindow, observationMode: target.mode,
                             windowID: target.window, fullyDispatched: sent, reusedActivation: true)
            }
            func remember(_ action: CuetInputLedger.Action, at hit: DesktopClickLedger.Target, sent: Bool) {
                inputHistory[owner, default: .init()].record(.init(action: action, target: hit, before: target.evidence, sent: sent))
            }
            func sendAccessibility(_ action: AgentDesktopAX.Action, to element: Element) async throws -> ActionReceipt {
                guard trustedAX else { throw Failure(message: "Plaude 尚未获准使用辅助功能，未操作控件。") }
                let hit = clickTarget(nil, element: element)
                var write: CuetInputLedger.Action?
                if case .setValue(let value) = action {
                    if element.value == value {
                        return .init(text: "输入框内容已经匹配，无需重写。", sharedWindow: sharedWindow,
                                     observationMode: target.mode, windowID: target.window, reusedActivation: true, verified: .written)
                    }
                    write = .write(value.hashValue)
                    if let write, let prior = repeated(write, at: hit) { return prior }
                }
                let activation: DesktopClickLedger.Target?
                if case .press = action { activation = clickTarget(nil, element: element) } else { activation = nil }
                if let activation, let receipt = reused(activation) { return receipt }
                let delivery: AgentDesktopAX.Delivery
                do {
                    delivery = try await accessibility.perform(action, on: element, valid: allowed)
                } catch is CancellationError {
                    if let activation { clickLedger.record(activation, owner: owner, dispatched: false) }
                    if let write { remember(write, at: hit, sent: false) }
                    throw CancellationError()
                }
                guard delivery.disposition != "not_delivered" else { throw Failure(message: delivery.text) }
                shouldClearObservation = true
                if let write { remember(write, at: hit, sent: delivery.ok) }
                if let activation {
                    clickLedger.record(activation, owner: owner, dispatched: delivery.ok)
                }
                if delivery.ok, let bounds = element.bounds {
                    let center = CGPoint(x: bounds.midX, y: bounds.midY)
                    if target.bounds.contains(center) {
                        let fromClick: Bool
                        if case .press = action { fromClick = true } else { fromClick = false }
                        if valid(), allowed(), !Task.isCancelled {
                            CuetActionCursor.shared.show(fromClick ? .click : .write, at: center, owner: owner, physical: false)
                        }
                        lastInputPoint = LastInputPoint(owner: target.owner, pid: target.pid, started: target.started,
                                                        window: target.window, bounds: target.bounds,
                                                        point: OrbPointerTransport.pointForInput(center))
                    }
                } else {
                    lastInputPoint = nil
                }
                return ActionReceipt(text: delivery.text, sharedWindow: sharedWindow, observationMode: target.mode,
                                     windowID: target.window, fullyDispatched: delivery.ok,
                                     verified: delivery.disposition == "delivered_verified" && delivery.ok
                                        ? (write != nil ? .written : .verified) : nil)
            }
            if kind == "click", clickCount == 1, trustedAX, let element, element.pressable,
               !element.writable, arguments["x"] == nil, arguments["y"] == nil {
                // Prefer the exact native reference, including controls observed
                // in AX mode. Only proven non-delivery can take the pointer path.
                rememberWindowOrder(for: target)
                do { return try await sendAccessibility(.press, to: element) }
                catch is Failure where target.mode != .accessibility && element.bounds != nil && CGPreflightPostEventAccess() {
                    try Task.checkCancellation()
                    guard allowed() else { throw CancellationError() }
                    _ = try verify(target, share: share)
                }
            }
            if kind == "press" {
                guard let element, element.pressable else { throw Failure(message: "该控件不支持按下。") }
                try Task.checkCancellation()
                rememberWindowOrder(for: target)
                return try await sendAccessibility(.press, to: element)
            }
            if kind == "set_text" || (kind == "type" && element?.writable == true && replace && !submit) {
                guard let element, element.writable, let text, text.utf16.count <= 2_000 else {
                    throw Failure(message: "该控件不支持填写，或填写内容无效。")
                }
                try Task.checkCancellation()
                return try await sendAccessibility(.setValue(text), to: element)
            }
            // Native control bounds are sufficient for focused typing/clicking
            // even when the model has no screenshot. Raw coordinates still
            // require the matching visual observation in screenPoint().
            let input: PointInput?
            let key: (CGKeyCode, CGEventFlags)?
            var wheelDelta: Double?
            switch kind {
            case "key":
                guard let name = arguments["key"] as? String, let parsed = Self.parseKey(name) else {
                    throw Failure(message: "不支持该按键。")
                }
                key = parsed
                input = nil
            case "type":
                guard let text, text.utf16.count <= 2_000, !text.isEmpty || replace || submit else {
                    throw Failure(message: "输入文字无效。")
                }
                key = nil
                let explicitInput = try points(arguments, target: target, element: element, optional: true)
                if let explicitInput {
                    input = explicitInput
                } else if let remembered = lastInputPoint,
                          remembered.matches(owner: target.owner, pid: target.pid, started: target.started,
                                             window: target.window, bounds: target.bounds) {
                    // Reuse the verified field point from a prior click on this exact unchanged window.
                    input = PointInput(point: remembered.point, end: nil)
                } else {
                    input = nil
                }
                guard input != nil || !replace && !submit else {
                    throw Failure(message: "替换或提交文字需要当前窗口中明确的输入框标签、控件编号或位置；也可以先点击该输入框再输入。未发送文字或按键。")
                }
            case "scroll":
                key = nil
                wheelDelta = try Self.scrollWheelDelta(arguments)
                input = try scrollPoints(arguments, target: target, element: element)
            case "click", "right_click", "drag":
                key = nil
                input = try points(arguments, target: target, element: element, drag: kind == "drag")
            default:
                throw Failure(message: "未知窗口操作。")
            }
            let isClick = kind == "click" || kind == "right_click"
            let activation = isClick ? input.map { clickTarget($0.point, element: element) } : nil
            if let activation, let receipt = reused(activation) { return receipt }
            let tracked: CuetInputLedger.Action?
            if kind == "type", let text, !text.isEmpty || replace {
                tracked = .write(text.hashValue)
            } else if let wheelDelta {
                tracked = .scroll(up: wheelDelta > 0)
            } else if submit || key?.0 == 36 {
                tracked = .submit
            } else {
                tracked = nil
            }
            let hit = clickTarget(input?.point, element: element)
            if let tracked, let prior = repeated(tracked, at: hit) { return prior }
            guard !Self.physicalInputBusy else {
                throw Failure(message: "桌面正在执行另一项前台输入，请重新观察后再操作。")
            }
            guard CGPreflightPostEventAccess() else {
                if kind == "click", clickCount == 1, let element, element.pressable, trustedAX, allowed() {
                    rememberWindowOrder(for: target)
                    return try await sendAccessibility(.press, to: element)
                }
                throw Failure(message: "macOS 未授权 Plaude 发送鼠标或键盘输入，本次未发送。")
            }
            try Task.checkCancellation()
            Self.physicalInputBusy = true
            let (lease, releasedKeyFocus) = borrowForegroundOverlays(overlapping: target.bounds)
            let borrowedOverlay = foregroundLease?.overlays.isEmpty == false
            defer {
                restoreForegroundOverlays(lease)
                Self.physicalInputBusy = false
            }
            let allowExistingPopup = kind == "type" || isClick || kind == "key"
            if !isFrontWindow(target, allowAttachedPopup: allowExistingPopup) || releasedKeyFocus {
                if !isFrontWindow(target, allowAttachedPopup: allowExistingPopup),
                   case .application = target.scope, let selected = application,
                   let next = navigatedWindow(selected), next.id != target.window {
                    throw Failure(message: "应用已切到另一个窗口，未抬起旧窗口。请先观察新窗口。",
                                  requiresFreshObservation: true)
                }
                if NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid || releasedKeyFocus {
                    if NSApp?.isActive == true { NSApp?.yieldActivation(to: app) }
                    _ = app.activate(options: [.activateIgnoringOtherApps])
                    let activationDeadline = ContinuousClock.now + .milliseconds(700)
                    while NSWorkspace.shared.frontmostApplication?.processIdentifier != target.pid,
                          ContinuousClock.now < activationDeadline {
                        guard allowed() else { throw CancellationError() }
                        try await Task.sleep(for: .milliseconds(15))
                    }
                    if releasedKeyFocus {
                        try await Task.sleep(for: .milliseconds(15))
                    }
                }
                try Task.checkCancellation()
                guard allowed() else { throw CancellationError() }
                _ = try verify(target, share: share)
                guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else {
                    throw Failure(message: "macOS 尚未把指定应用切到前台，未发送输入。")
                }
                if !isFrontWindow(target, allowAttachedPopup: allowExistingPopup),
                   let window = Self.axWindow(pid: target.pid, bounds: target.bounds,
                                              title: windowInfo(id: target.window, pid: target.pid)?.title) {
                    // Activation can reorder an app's windows. Only raise the positively
                    // matched window after the workspace has transferred foreground focus.
                    AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                }
                let deadline = ContinuousClock.now + .milliseconds(400)
                while !isFrontWindow(target, allowAttachedPopup: allowExistingPopup), ContinuousClock.now < deadline {
                    guard allowed() else { throw CancellationError() }
                    try await Task.sleep(for: .milliseconds(20))
                }
            }

            func foreground(allowAttachedPopup: Bool = false) throws {
                try Task.checkCancellation()
                _ = try verify(target, share: share)
                // A checked WindowServer ID and the foreground PID also work for
                // custom windows that expose no AXFocusedWindow during activation.
                guard allowed(), foregroundLease?.id == lease,
                      isFrontWindow(target, allowAttachedPopup: allowAttachedPopup) else {
                    throw Failure(message: "当前窗口或输入焦点已变化，请重新观察。", requiresFreshObservation: true)
                }
            }

            try foreground(allowAttachedPopup: allowExistingPopup)
            guard let source = CGEventSource(stateID: .hidSystemState) else {
                throw Failure(message: "无法生成 macOS 输入事件。")
            }
            if kind == "key" || isClick || kind == "drag" || kind == "type" && submit {
                rememberWindowOrder(for: target)
            }
            var posted = false
            var didWrite = false
            var didSubmit = false
            var verified: CuetActionEvidence.Receipt?
            var pointerAt: CGPoint?
            var postedClickCount = 0
            func sendKey(_ code: CGKeyCode, flags: CGEventFlags = [], unicode: [UniChar] = [],
                         allowAttachedPopup: Bool = false) async throws {
                try foreground(allowAttachedPopup: allowAttachedPopup)
                try postKey(code, flags: flags, unicode: unicode, source: source, pid: target.pid)
                if !unicode.isEmpty || code == 51 { didWrite = true }
                if code == 36 { didSubmit = true }
                posted = true
                shouldClearObservation = true
                try await Task.sleep(for: .milliseconds(8))
            }
            func sendPointer(_ action: OrbPointerTransport.Action, through points: [CGPoint]) async throws {
                var hitCloakedOverlay = false
                func pointerBlocker() -> String? {
                    hitCloakedOverlay = false
                    guard !Task.isCancelled, allowed() else { return "requestExpired" }
                    guard foregroundLease?.id == lease else { return "inputLeaseEnded" }
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return "foregroundChanged" }
                    let windows = visibleWindows()
                    guard (try? verify(target, share: share, windows: windows)) != nil else { return "windowChanged" }
                    let appWindows = applicationWindows(pid: target.pid, from: windows)
                    guard isFrontWindow(target, appWindows: appWindows, allowAttachedPopup: allowExistingPopup) else {
                        return "anotherTargetWindowIsFront"
                    }
                    for point in points {
                        guard target.bounds.contains(point) else { return "pointOutOfBounds" }
                        let screenPoint = PiriGestureGeometry.appKit(point)
                        var hit = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: 0)
                        // WindowServer can report our own transparent feedback
                        // outline even when AppKit routes events through it.
                        // Walk only our verified, non-interactive surfaces.
                        var skipped = Set<Int>()
                        while hit > 0, hit != target.window, skipped.insert(hit).inserted,
                              let own = NSApp?.window(withWindowNumber: hit), own.ignoresMouseEvents,
                              windows.contains(where: {
                                  $0[kCGWindowNumber as String] as? Int == hit &&
                                  $0[kCGWindowOwnerPID as String] as? Int == Int(getpid())
                              }) {
                            hit = NSWindow.windowNumber(at: screenPoint, belowWindowWithWindowNumber: hit)
                        }
                        if hit != target.window {
                            let hitOwnerPID = windows.first {
                                ($0[kCGWindowNumber as String] as? Int) == hit
                            }?[kCGWindowOwnerPID as String] as? Int
                            // Allow same-PID attached popups/child views (e.g. CEF search suggestions)
                            // once target.window is verified as the active top-level window.
                            if hitOwnerPID == Int(target.pid) { continue }
                            hitCloakedOverlay = foregroundLease?.overlays.contains {
                                $0.window.windowNumber == hit && $0.window.ignoresMouseEvents
                            } == true
                            return "pointObscured hit=\(hit) point=\(Int(point.x)),\(Int(point.y))"
                        }
                    }
                    return nil
                }
                var blocker: String?
                if borrowedOverlay {
                    // AppKit can update ignoresMouseEvents before WindowServer's hit test
                    // sees the change. Wait only for a positively identified Piri overlay.
                    let cloakDeadline = ContinuousClock.now + .milliseconds(100)
                    blocker = pointerBlocker()
                    while hitCloakedOverlay, ContinuousClock.now < cloakDeadline {
                        try await Task.sleep(for: .milliseconds(10))
                        blocker = pointerBlocker()
                    }
                }
                let result: OrbPointerTransport.Outcome
                do {
                    result = try await OrbPointerTransport.dispatch(action, windowID: target.window, bounds: target.bounds, owner: owner) {
                        blocker = pointerBlocker()
                        return blocker == nil
                    }
                } catch {
                    if let blocker {
                        Self.logger.info("pointer withheld window=\(target.window) reason=\(blocker, privacy: .public)")
                        if blocker.hasPrefix("pointObscured") || blocker == "pointOutOfBounds" {
                            throw Failure(message: "目标坐标被其他窗口覆盖或超出当前窗口，未发送前台输入。")
                        }
                        if blocker == "windowChanged" || blocker == "anotherTargetWindowIsFront" {
                            throw Failure(message: "输入前窗口已变化，未发送前台输入。", requiresFreshObservation: true)
                        }
                        if blocker == "foregroundChanged" {
                            throw Failure(message: "macOS 的前台应用在输入前发生变化，未发送前台输入。")
                        }
                    }
                    throw error
                }
                posted = true
                shouldClearObservation = true
                if case .uncertain(let detail) = result {
                    Self.logger.error("pointer uncertain window=\(target.window) reason=\(blocker ?? "transport", privacy: .public) detail=\(detail, privacy: .private)")
                    throw Failure(message: "前台输入可能只完成了一部分，请先核对窗口状态。")
                }
            }
            func sendClick(_ point: CGPoint, count: Int = 1) async throws {
                let location = OrbPointerTransport.pointForInput(point)
                try await sendPointer(.click(location, count: count, button: kind == "right_click" ? .right : .left),
                                      through: [location])
                pointerAt = location
                postedClickCount += count
            }
            let delivered: String
            let fullyDispatched: Bool
            do {
                if let (code, flags) = key {
                    try await sendKey(code, flags: flags, allowAttachedPopup: true)
                } else if kind == "type", let text {
                    var field = input.flatMap { Self.focusedTextField(pid: target.pid, at: $0.point) }
                    if let input, field == nil {
                        let reusesClick = lastInputPoint.map {
                            $0.fromClick && target.imageSize != nil
                                && $0.matches(owner: owner, pid: target.pid, started: target.started,
                                              window: target.window, bounds: target.bounds)
                                && clickTarget($0.point, element: nil).matches(hit)
                        } == true
                        if reusesClick {
                            // Some custom fields expose no AX focused element.
                            // Keep the one click already delivered to this field.
                            try foreground(allowAttachedPopup: true)
                            guard !IsSecureEventInputEnabled(), !Self.hasSecureFocusedField(pid: target.pid) else {
                                throw Failure(message: "当前是受保护的输入，不会发送文字。")
                            }
                        } else {
                            try await sendClick(input.point)
                            try await Task.sleep(for: .milliseconds(25))
                            field = Self.focusedTextField(pid: target.pid, at: input.point)
                        }
                    }
                    let expected = field.flatMap { Self.expectedValue(of: $0, inserting: text, replace: replace) }
                    let matches = replace && field.flatMap { Self.attribute($0, kAXValueAttribute) as? String } == text
                    if replace && !matches {
                        try foreground(allowAttachedPopup: true)
                        if field.map(Self.selectEntireField) != true {
                            // Always deliver Cmd+A directly to target.pid via postToPid — never to
                            // .cghidEventTap — so user-remapped global macOS hotkeys (e.g. Cmd+A
                            // bound to screenshot capture) can never be hijacked by WindowServer.
                            try await sendKey(0, flags: .maskCommand, allowAttachedPopup: true)
                            try await Task.sleep(for: .milliseconds(16))
                            if let field, !Self.isEntireFieldSelected(field), !Self.clearFieldValue(field) {
                                // Bare WebKit inputs without an Edit menu can ignore postToPid Cmd+A;
                                // fall back to process-targeted selection keys without touching HID hotkeys.
                                try await sendKey(125, flags: .maskCommand, allowAttachedPopup: true)
                                try await sendKey(126, flags: [.maskCommand, .maskShift], allowAttachedPopup: true)
                                try await Task.sleep(for: .milliseconds(12))
                            }
                        }
                        if text.isEmpty, field.map(Self.fieldHasText) ?? true {
                            try await sendKey(51, allowAttachedPopup: true)
                        }
                    }
                    if !matches {
                        for chunk in Self.unicodeChunks(text) {
                            try await sendKey(0, unicode: chunk, allowAttachedPopup: true)
                        }
                    }
                    if let field, let input, let expected {
                        let deadline = ContinuousClock.now + .milliseconds(submit ? 320 : 100)
                        while true {
                            try foreground(allowAttachedPopup: true)
                            guard let focused = Self.focusedTextField(pid: target.pid, at: input.point),
                                  CFEqual(focused, field) else { break }
                            if Self.attribute(focused, kAXValueAttribute) as? String == expected {
                                verified = .written
                                break
                            }
                            guard ContinuousClock.now < deadline else { break }
                            try await Task.sleep(for: .milliseconds(16))
                        }
                        if submit && verified == nil { throw Failure(message: "未核实输入框文字，未提交。") }
                    }
                    if submit {
                        try await sendKey(36, allowAttachedPopup: true)
                    }
                } else if isClick, let input {
                    let count = clickCount == 2 ? 2 : 1
                    try await sendClick(input.point, count: count)
                } else if kind == "drag", let input, let end = input.end {
                    let start = OrbPointerTransport.pointForInput(input.point)
                    let end = OrbPointerTransport.pointForInput(end)
                    let route = (0...10).map { step in
                        let fraction = CGFloat(step) / 10
                        return CGPoint(x: start.x + (end.x - start.x) * fraction,
                                       y: start.y + (end.y - start.y) * fraction)
                    }
                    try await sendPointer(.drag(start, to: end), through: route)
                } else if let input, let delta = wheelDelta {
                    let location = OrbPointerTransport.pointForInput(input.point)
                    try await sendPointer(.scroll(location, delta: delta, lines: arguments["delta"] == nil), through: [location])
                    pointerAt = location
                } else {
                    throw Failure(message: "无法生成指定输入。")
                }
                if borrowedOverlay {
                    // Keep the cloaked surface out of WindowServer hit-testing
                    // briefly after posting. The input can outlive this Swift
                    // dispatch, even though the target window was verified.
                    try await Task.sleep(for: .milliseconds(35))
                }
                try Task.checkCancellation()
                guard allowed(), foregroundLease?.id == lease else {
                    throw Failure(message: "此次桌面操作已结束。")
                }
                if let delta = wheelDelta {
                    delivered = "已向当前窗口指定位置发送向\(delta > 0 ? "上" : "下")的滚轮事件，请以随后观察的内容确认是否移动。"
                } else if kind == "type", submit {
                    delivered = "已发送回车，核对新画面中的提交结果，不要重复填写或提交。"
                } else if verified == .written {
                    delivered = "已核对输入框内容，文字与请求一致。"
                } else if kind == "type" {
                    delivered = "已向输入框发送文字。请以随后观察的状态确认结果。"
                } else if kind == "right_click" {
                    delivered = "已发送右键点击，请核对上下文菜单。"
                } else if kind == "click", clickCount == 1 {
                    delivered = "已点击当前窗口指定位置（若点击的是输入框，可直接用 desktop_action(kind=type) 输入文字，无需再次点击）。请以随后观察的状态确认结果。"
                } else {
                    delivered = "已向当前窗口发送输入，请以随后观察的状态确认结果。"
                }
                fullyDispatched = true
            } catch {
                guard posted else { throw error }
                delivered = "已发出部分或全部前台输入。请先重新观察实际状态，再决定是否需要继续。"
                fullyDispatched = false
            }
            if let tracked, didWrite || didSubmit || wheelDelta != nil || verified == .written {
                remember(tracked, at: hit, sent: fullyDispatched)
            }
            if didSubmit && tracked != .submit { remember(.submit, at: hit, sent: fullyDispatched) }
            if let activation {
                clickLedger.record(activation, owner: owner, dispatched: fullyDispatched)
            }
            if fullyDispatched {
                if kind == "click", clickCount == 1, let point = pointerAt {
                    lastInputPoint = LastInputPoint(owner: target.owner, pid: target.pid, started: target.started,
                                                    window: target.window, bounds: target.bounds,
                                                    point: point,
                                                    fromClick: true)
                } else if kind == "type", let point = input?.point {
                    if didWrite && verified == .written && !didSubmit {
                        CuetActionCursor.shared.show(.write, at: point, owner: owner, physical: postedClickCount > 0)
                    }
                    lastInputPoint = LastInputPoint(owner: target.owner, pid: target.pid, started: target.started,
                                                    window: target.window, bounds: target.bounds,
                                                    point: OrbPointerTransport.pointForInput(point))
                } else {
                    // Shortcuts (key), double-clicks, drags, and scrolls can move focus.
                    lastInputPoint = nil
                }
            } else {
                lastInputPoint = nil
            }
            if let pointerAt {
                let imageWidth = target.imageSize.map { Int($0.width) } ?? 0
                let imageHeight = target.imageSize.map { Int($0.height) } ?? 0
                Self.logger.info("pointer window=\(target.window) point=\(Int(pointerAt.x)),\(Int(pointerAt.y)) image=\(imageWidth)x\(imageHeight) clicks=\(postedClickCount)")
            }
            return ActionReceipt(text: delivered, sharedWindow: sharedWindow, observationMode: target.mode, windowID: target.window,
                                 pointerLocation: pointerAt, postedClickCount: postedClickCount, fullyDispatched: fullyDispatched,
                                 verified: fullyDispatched ? verified : nil)
        } catch let failure as Failure {
            if failure.requiresFreshObservation {
                shouldClearObservation = true
                lastInputPoint = nil
            }
            throw failure
        }
    }

    private func borrowForegroundOverlays(overlapping quartzBounds: CGRect) -> (id: UUID, releasedKeyFocus: Bool) {
        let targetFrame = PiriGestureGeometry.appKit(quartzBounds)
        var releasedKeyFocus = NSApp?.isActive == true
        let allVisible = NSApp?.windows.filter { $0.isVisible && !$0.isMiniaturized && $0.windowNumber > 0 } ?? []
        for window in allVisible {
            if let panel = window as? PiriFloatingPanel {
                if panel.isKeyWindow || panel.firstResponder != nil {
                    panel.makeFirstResponder(nil)
                    if panel.isKeyWindow {
                        panel.resignKey()
                        releasedKeyFocus = true
                    }
                }
            } else if window.isKeyWindow {
                window.makeFirstResponder(nil)
                releasedKeyFocus = true
            }
        }
        let windows = allVisible.filter { $0.frame.intersects(targetFrame) }
        let overlays = windows.map {
            ForegroundOverlay(window: $0, ignoredMouseEvents: $0.ignoresMouseEvents, sharing: $0.sharingType)
        }
        // Mirror Claudex's temporary overlay cloak for native input. Both
        // the compact panel and workspace can be present over the target.
        for overlay in overlays {
            if let panel = overlay.window as? PiriFloatingPanel {
                panel.setPhysicalInputCloaked(true)
            } else {
                overlay.window.ignoresMouseEvents = true
            }
            overlay.window.sharingType = .none
        }
        let id = UUID()
        foregroundLease = ForegroundLease(id: id, overlays: overlays)
        return (id, releasedKeyFocus)
    }

    private func restoreForegroundOverlays(_ id: UUID? = nil) {
        guard let lease = foregroundLease, id == nil || lease.id == id else { return }
        foregroundLease = nil
        for overlay in lease.overlays {
            if let panel = overlay.window as? PiriFloatingPanel {
                panel.setPhysicalInputCloaked(false)
            } else {
                overlay.window.ignoresMouseEvents = overlay.ignoredMouseEvents
            }
            overlay.window.sharingType = overlay.sharing
        }
    }

    private func findWindow(
        _ selected: ApplicationTarget,
        deadline: TimeInterval,
        valid: () -> Bool
    ) async throws -> WindowInfo {
        if let navigation = selected.navigation {
            // Let a just-dispatched native click reach the app before sampling
            // whether it opened a separate surface.
            let remaining = 0.045 - (ProcessInfo.processInfo.systemUptime - navigation.dispatchedAt)
            if remaining > 0 { try await Task.sleep(for: .seconds(remaining)) }
        }
        repeat {
            try Task.checkCancellation()
            guard valid(), application?.id == selected.id else { throw Failure(message: "此次窗口观察已过期。") }
            let windows = applicationWindows(pid: selected.pid)
            if let next = navigatedWindow(selected, windows: windows) { return next }
            if let current = windows.first(where: { selected.window == nil || $0.id == selected.window }) { return current }
            // Exact-window callers are validated before reaching this path.
            // For an application observation, a closed old window must not
            // permanently block its remaining windows.
            if let front = windows.first { return front }
            if ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
        } while ProcessInfo.processInfo.systemUptime < deadline
        throw Failure(message: "应用暂时没有可观察的普通窗口。若窗口已关闭或最小化，可用 desktop_app 的 open 和 observe=true 恢复窗口。")
    }

    private func rememberWindowOrder(for target: Target) {
        guard case .application = target.scope else { return }
        let windows = applicationWindows(pid: target.pid)
        application?.navigation = Navigation(
            source: target.window, previousTop: windows.first?.id, previousWindows: Set(windows.map(\.id)),
            dispatchedAt: ProcessInfo.processInfo.systemUptime
        )
    }

    private func navigatedWindow(_ selected: ApplicationTarget, windows: [WindowInfo]? = nil) -> WindowInfo? {
        guard selected.fixedWindow == nil, let navigation = selected.navigation,
              ProcessInfo.processInfo.systemUptime - navigation.dispatchedAt < 5 else { return nil }
        let current = windows ?? applicationWindows(pid: selected.pid)
        guard let front = current.first, front.id != navigation.source else { return nil }
        if let source = current.first(where: { $0.id == navigation.source }),
           Self.isAttachedPopupWindow(title: front.title, bounds: front.bounds, over: source.bounds) {
            return nil
        }
        // An existing window only becomes the target after a real focus
        // transition. A pre-existing player in front of a background main
        // window never qualifies merely because it was already on top.
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == selected.pid,
           let previousTop = navigation.previousTop, front.id != previousTop { return front }
        if !navigation.previousWindows.contains(front.id),
           current.filter({ !navigation.previousWindows.contains($0.id) }).count == 1 { return front }
        return nil
    }

    private func verify(_ target: Target, share: ScreenShare, windows: [[String: Any]]? = nil) throws -> NSRunningApplication {
        let sameSource: Bool
        switch target.scope {
        case .shared(let generation):
            sameSource = share.sharing && share.generation == generation
                && share.source?.windowID == target.window && share.source?.pid == Int(target.pid)
        case .application(let id):
            sameSource = application?.id == id && application?.window == target.window
        }
        guard sameSource else {
            throw Failure(message: "原来的窗口绑定已失效，未发送输入。")
        }
        guard ProcessInfo.processInfo.systemUptime - target.observedAt < 60 else {
            throw Failure(message: "窗口观察已过期，请重新观察。", requiresFreshObservation: true)
        }
        let app = try running(pid: target.pid, started: target.started)
        guard applicationWindows(pid: target.pid, from: windows).first(where: { $0.id == target.window })?.bounds == target.bounds else {
            throw Failure(message: "目标窗口或位置已变化，请重新观察。", windowMoved: true)
        }
        return app
    }

    private func running(pid: pid_t, started: Date) throws -> NSRunningApplication {
        guard pid != ProcessInfo.processInfo.processIdentifier,
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated, app.desktopProcessStart == started else {
            throw Failure(message: "目标应用进程已结束或被替换。")
        }
        return app
    }

    private static let observationMaxLongEdge: CGFloat = 1_280

    static func observationImageSize(for bounds: CGRect) -> CGSize {
        let longest = max(1, max(bounds.width, bounds.height))
        let factor = min(1.0, observationMaxLongEdge / longest)
        return CGSize(
            width: max(1, (bounds.width * factor).rounded()),
            height: max(1, (bounds.height * factor).rounded())
        )
    }

    private func capture(window: WindowInfo, pid: pid_t, started: Date, returnImage: Bool,
                         readText: Bool, readNavigation: Bool) async throws -> WindowImage {
        let maximumEdge = readText ? 1920 : Int(Self.observationMaxLongEdge)
        let pixels = try await ClaudexDesktopClient.capture(
            pid: pid, started: started, windowID: window.id, bounds: window.bounds,
            maximumEdge: maximumEdge, scale: readText ? 2 : 1
        )
        let captureSize = CGSize(width: pixels.width, height: pixels.height)
        let needsDownscale = returnImage
            && (pixels.width > Int(Self.observationMaxLongEdge) || pixels.height > Int(Self.observationMaxLongEdge))
        let deliveredSize = needsDownscale ? Self.observationImageSize(for: window.bounds) : captureSize
        async let text: PiriWindowText.Frame? = readText ? PiriWindowText.readFrame(pixels) : nil
        let interactionImage: CGImage? = if readNavigation {
            pixels.cropping(to: CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height / 3))
        } else {
            returnImage && !readText ? pixels : nil
        }
        async let navigation = Self.readNavigationFrame(interactionImage)
        var image: Data?
        if returnImage {
            image = await Task.detached(priority: .userInitiated, operation: {
                let surface = needsDownscale ? Self.resized(pixels, to: deliveredSize) : pixels
                return ScreenOutput.jpeg(Self.coordinateGrid(surface))
            }).value
            guard image != nil || readText || readNavigation else { throw Failure(message: "目标窗口画面暂时无法编码。") }
        }
        let scaledText = needsDownscale ? try await text?.scaled(from: captureSize, to: deliveredSize) : try await text
        let scaledNavigation = needsDownscale ? try await navigation?.scaled(from: captureSize, to: deliveredSize) : try await navigation
        return WindowImage(data: image, size: deliveredSize,
                           bounds: window.bounds, text: scaledText, navigation: scaledNavigation)
    }

    private nonisolated static func resized(_ image: CGImage, to size: CGSize) -> CGImage {
        let targetWidth = max(1, Int(size.width.rounded()))
        let targetHeight = max(1, Int(size.height.rounded()))
        guard image.width != targetWidth || image.height != targetHeight else { return image }
        guard let canvas = CGContext(data: nil, width: targetWidth, height: targetHeight,
                                     bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        canvas.interpolationQuality = .high
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return canvas.makeImage() ?? image
    }


    private nonisolated static func readNavigationFrame(_ image: CGImage?) async throws -> PiriWindowText.Frame? {
        guard let image else { return nil }
        return try await PiriWindowText.readInteractionFrame(image)
    }

    private nonisolated static func coordinateGrid(_ image: CGImage) -> CGImage {
        let width = image.width
        let height = image.height
        guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        canvas.setStrokeColor(CGColor(gray: 1, alpha: 0.17))
        canvas.setLineWidth(0.5)
        for x in stride(from: 200, to: width, by: 200) {
            canvas.move(to: CGPoint(x: x, y: 0))
            canvas.addLine(to: CGPoint(x: x, y: height))
        }
        for y in stride(from: 100, to: height, by: 100) {
            canvas.move(to: CGPoint(x: 0, y: height - y))
            canvas.addLine(to: CGPoint(x: width, y: height - y))
        }
        canvas.strokePath()
        let attributes: [NSAttributedString.Key: Any] = [
            .init(kCTFontAttributeName as String): CTFontCreateWithName("Menlo" as CFString, 10, nil),
            .init(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: 1)
        ]
        for y in stride(from: 100, to: height, by: 100) {
            for x in stride(from: 0, to: width, by: 200) {
                let label = NSAttributedString(string: "\(x),\(y)", attributes: attributes)
                let line = CTLineCreateWithAttributedString(label)
                let labelWidth = Int(CTLineGetTypographicBounds(line, nil, nil, nil)) + 5
                canvas.setFillColor(CGColor(gray: 0, alpha: 0.65))
                canvas.fill(CGRect(x: x + 2, y: height - y - 13, width: labelWidth, height: 12))
                canvas.textPosition = CGPoint(x: x + 4, y: height - y - 10)
                CTLineDraw(line, canvas)
            }
        }
        return canvas.makeImage() ?? image
    }

    private func points(
        _ arguments: [String: Any],
        target: Target,
        element: Element?,
        drag: Bool = false,
        optional: Bool = false
    ) throws -> PointInput? {
        let origin: CGPoint
        if let element {
            guard !drag, let bounds = element.bounds, !bounds.isEmpty else {
                throw Failure(message: "当前控件没有可用的前台输入位置。")
            }
            origin = CGPoint(x: bounds.midX, y: bounds.midY)
        } else if let x = arguments["x"] as? Double, let y = arguments["y"] as? Double {
            origin = try screenPoint(x: x, y: y, target: target)
        } else if optional, arguments["x"] == nil, arguments["y"] == nil {
            return nil
        } else {
            throw Failure(message: "需要当前窗口观察中的截图坐标或控件索引。")
        }
        guard target.bounds.contains(origin) else { throw Failure(message: "目标位置超出当前窗口。") }
        var end: CGPoint?
        if drag {
            guard let x = arguments["toX"] as? Double, let y = arguments["toY"] as? Double else {
                throw Failure(message: "缺少拖动终点。")
            }
            end = try screenPoint(x: x, y: y, target: target)
        }
        return PointInput(point: origin, end: end)
    }

    private func screenPoint(x: Double, y: Double, target: Target) throws -> CGPoint {
        guard let size = target.imageSize, let bounds = target.imageBounds,
              x.isFinite, y.isFinite, x >= 0, y >= 0, x < size.width, y < size.height else {
            throw Failure(message: "坐标需位于本次窗口观察的截图内。")
        }
        return CGPoint(x: bounds.minX + x / size.width * bounds.width,
                       y: bounds.minY + y / size.height * bounds.height)
    }

    private func scrollPoints(_ arguments: [String: Any], target: Target, element: Element?) throws -> PointInput? {
        if arguments["anchor_x"] != nil || arguments["anchor_y"] != nil {
            guard let anchor = Self.fractionalScrollAnchor(arguments, inside: target.bounds) else {
                throw Failure(message: "滚轮锚点需要两个 0 到 1 之间的数字，请指定目标内容区域。")
            }
            return PointInput(point: anchor, end: nil)
        }
        if arguments["x"] != nil || arguments["y"] != nil {
            return try points(arguments, target: target, element: nil)
        }
        if let bounds = element?.bounds {
            let visible = target.bounds.intersection(bounds)
            if !visible.isEmpty {
                return PointInput(point: CGPoint(x: visible.midX, y: visible.midY), end: nil)
            }
        }
        guard element == nil else { throw Failure(message: "指定的滚动控件不在窗口可见范围。") }
        let anchor = Self.defaultScrollAnchor(in: target.bounds, areas: target.scrollAreas)
        return PointInput(point: anchor, end: nil)
    }

    static func defaultScrollAnchor(in bounds: CGRect, areas: [CGRect] = []) -> CGPoint {
        // Prefer the main visible document to a narrow sidebar or a text field.
        // Use window coordinates throughout, including on secondary screens.
        let visible = areas.map { bounds.intersection($0) }.filter {
            !$0.isEmpty && $0.width >= min(120, bounds.width * 0.4) && $0.height >= bounds.height * 0.24
        }
        let pane = visible.max { $0.width * $0.height < $1.width * $1.height } ?? bounds
        return CGPoint(x: pane.midX, y: pane.minY + pane.height * 0.55)
    }

    private static func fractionalScrollAnchor(_ arguments: [String: Any], inside bounds: CGRect) -> CGPoint? {
        guard let x = arguments["anchor_x"] as? Double, let y = arguments["anchor_y"] as? Double,
              x.isFinite, y.isFinite, x > 0, x < 1, y > 0, y < 1 else { return nil }
        return CGPoint(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height)
    }

    private static func scrollWheelDelta(_ arguments: [String: Any]) throws -> Double {
        let delta = arguments["delta"] as? Double
        if arguments["delta"] != nil, delta?.isFinite != true || delta == 0 {
            throw Failure(message: "滚轮幅度需要是非零有限数字。")
        }
        if let direction = arguments["direction"] {
            guard let direction = (direction as? String)?.lowercased(), direction == "up" || direction == "down" else {
                throw Failure(message: "滚轮方向需要是 up 或 down。")
            }
            return abs(delta ?? 300) * (direction == "up" ? 1 : -1)
        }
        guard let delta else { throw Failure(message: "需要指定滚轮方向，或提供带符号的滚动幅度。") }
        return delta
    }

    static func validateWheelFixtures() throws {
        let bounds = CGRect(x: -1_440, y: -80, width: 800, height: 500)
        let up = try scrollWheelDelta(["direction": "up"])
        let down = try scrollWheelDelta(["direction": "down", "delta": 245.0])
        let legacyUp = try scrollWheelDelta(["delta": 120.0])
        let legacyDown = try scrollWheelDelta(["delta": -120.0])
        let document = CGRect(x: -960, y: -30, width: 340, height: 450)
        guard document.contains(defaultScrollAnchor(in: bounds, areas: [document,
                CGRect(x: -1440, y: -80, width: 180, height: 500), document.offsetBy(dx: 500, dy: 0)])),
              up == 300, down == -245, legacyUp == 120, legacyDown == -120,
              (try? scrollWheelDelta(["direction": "up", "delta": 0.0])) == nil,
              (try? scrollWheelDelta([:])) == nil,
              fractionalScrollAnchor(["anchor_x": 0.75, "anchor_y": 0.40], inside: bounds) == CGPoint(x: -840, y: 120),
              fractionalScrollAnchor(["anchor_x": 0.5], inside: bounds) == nil else {
            throw Failure(message: "定点滚轮的方向或窗口坐标自检失败。")
        }
        // Verify Claudex-parity <=1280px VLM coordinate sizing and exact Quartz round-trip on multi-monitor bounds.
        let wideWindow = CGRect(x: 1_920, y: 30, width: 1_920, height: 1_050)
        let vlmSize = observationImageSize(for: wideWindow)
        let smallWindow = CGRect(x: -900, y: 100, width: 560, height: 310)
        let smallSize = observationImageSize(for: smallWindow)
        guard vlmSize == CGSize(width: 1_280, height: 700),
              smallSize == CGSize(width: 560, height: 310) else {
            throw Failure(message: "视觉观察截图尺寸上限自检失败。")
        }
        // Verify Claudex-parity lastInputPoint continuity & attached popup classification.
        let ownerA = UUID()
        let ownerB = UUID()
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        let savedPoint = LastInputPoint(owner: ownerA, pid: 42, started: started, window: 100,
                                        bounds: wideWindow, point: CGPoint(x: 2_300, y: 72))
        guard savedPoint.matches(owner: ownerA, pid: 42, started: started, window: 100, bounds: wideWindow),
              !savedPoint.matches(owner: ownerB, pid: 42, started: started, window: 100, bounds: wideWindow),
              !savedPoint.matches(owner: ownerA, pid: 42, started: started, window: 101, bounds: wideWindow),
              !savedPoint.matches(owner: ownerA, pid: 42, started: started, window: 100,
                                  bounds: wideWindow.offsetBy(dx: 10, dy: 0)) else {
            throw Failure(message: "输入框坐标延续校验自检失败。")
        }
        let searchDropdown = CGRect(x: 2_200, y: 80, width: 380, height: 420)
        let separatePlayer = CGRect(x: 2_000, y: 120, width: 1_280, height: 820)
        guard isAttachedPopupWindow(title: "", bounds: searchDropdown, over: wideWindow),
              !isAttachedPopupWindow(title: "搜索结果", bounds: searchDropdown, over: wideWindow),
              !isAttachedPopupWindow(title: "", bounds: separatePlayer, over: wideWindow),
              !isAttachedPopupWindow(title: "", bounds: CGRect(x: 0, y: 0, width: 300, height: 300), over: wideWindow) else {
            throw Failure(message: "附属搜索下拉浮窗识别自检失败。")
        }
        guard ClaudexDesktopClient.validateDeliveredSurface(
                  imageWidth: 1_584, imageHeight: 1_128, bounds: CGRect(x: 0, y: 0, width: 1_057, height: 752),
                  reportedScale: (1_584.0 / 1_057.0, 1_128.0 / 752.0),
                  requestedWidth: 1_586, requestedHeight: 1_128
              ),
              ClaudexDesktopClient.validateDeliveredSurface(
                  imageWidth: 2_114, imageHeight: 1_504, bounds: CGRect(x: 0, y: 0, width: 1_057, height: 752),
                  reportedScale: (2.0, 2.0),
                  requestedWidth: 1_057, requestedHeight: 752
              ),
              !ClaudexDesktopClient.validateDeliveredSurface(
                  imageWidth: 1_800, imageHeight: 1_128, bounds: CGRect(x: 0, y: 0, width: 1_057, height: 752),
                  reportedScale: (1_800.0 / 1_057.0, 1_128.0 / 752.0),
                  requestedWidth: 1_586, requestedHeight: 1_128
              ) else {
            throw Failure(message: "SCK 实际像素比例校验自检失败。")
        }
    }

    private func postKey(
        _ key: CGKeyCode, flags: CGEventFlags = [], unicode: [UniChar] = [], source: CGEventSource, pid: pid_t
    ) throws {
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else {
            throw Failure(message: "无法生成键盘输入。")
        }
        down.flags = flags
        up.flags = flags
        OrbPointerTransport.markSynthetic(down)
        OrbPointerTransport.markSynthetic(up)
        if !unicode.isEmpty {
            down.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode)
            up.keyboardSetUnicodeString(stringLength: unicode.count, unicodeString: unicode)
        }
        down.postToPid(pid)
        up.postToPid(pid)
    }

    private static func unicodeChunks(_ text: String) -> [[UniChar]] {
        var output: [[UniChar]] = []
        var chunk: [UniChar] = []
        for scalar in text.unicodeScalars {
            let units = String(scalar).utf16
            if chunk.count + units.count > 16 {
                output.append(chunk)
                chunk.removeAll(keepingCapacity: true)
            }
            chunk.append(contentsOf: units)
        }
        if !chunk.isEmpty { output.append(chunk) }
        return output
    }

    static func isAttachedPopupWindow(title: String?, bounds: CGRect, over targetBounds: CGRect) -> Bool {
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard trimmed.isEmpty, bounds.width > 0, bounds.height > 0,
              targetBounds.width > 0, targetBounds.height > 0 else { return false }
        return bounds.width < targetBounds.width * 0.65
            && bounds.height < targetBounds.height * 0.75
            && bounds.intersects(targetBounds)
    }

    private func isFrontWindow(_ target: Target, appWindows: [WindowInfo]? = nil,
                               allowAttachedPopup: Bool = false) -> Bool {
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.pid else { return false }
        let windows = appWindows ?? applicationWindows(pid: target.pid)
        guard let matched = windows.first(where: { $0.id == target.window }),
              matched.bounds == target.bounds else { return false }
        if windows.first?.id == target.window { return true }
        guard allowAttachedPopup else { return false }
        for above in windows.prefix(while: { $0.id != target.window }) {
            guard Self.isAttachedPopupWindow(title: above.title, bounds: above.bounds, over: target.bounds) else {
                return false
            }
        }
        return true
    }

    private func visibleWindows() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    }

    private func applicationWindows(pid: pid_t, from windows: [[String: Any]]? = nil) -> [WindowInfo] {
        (windows ?? visibleWindows()).compactMap { row -> WindowInfo? in
            guard row[kCGWindowOwnerPID as String] as? Int == Int(pid),
                  row[kCGWindowLayer as String] as? Int == 0,
                  (row[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let number = row[kCGWindowNumber as String] as? Int,
                  let bounds = self.bounds(of: row), bounds.width > 60, bounds.height > 60 else { return nil }
            return WindowInfo(id: number, bounds: bounds, title: row[kCGWindowName as String] as? String)
        }
    }

    private func windowInfo(id: Int, pid: pid_t) -> WindowInfo? { applicationWindows(pid: pid).first { $0.id == id } }

    private func bounds(of info: [String: Any]) -> CGRect? {
        guard let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
        return CGRect(dictionaryRepresentation: bounds)
    }

    private nonisolated static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    private nonisolated static func axBounds(_ element: AXUIElement) -> CGRect? {
        axBounds(position: attribute(element, kAXPositionAttribute), size: attribute(element, kAXSizeAttribute))
    }

    private nonisolated static func axBounds(position: CFTypeRef?, size: CFTypeRef?) -> CGRect? {
        guard let position, CFGetTypeID(position) == AXValueGetTypeID(),
              let size, CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin),
              AXValueGetValue(size as! AXValue, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }

    private nonisolated static func hasSecureFocusedField(pid: pid_t) -> Bool {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.08)
        guard let focused = attribute(root, kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return attribute(unsafeBitCast(focused, to: AXUIElement.self), kAXSubroleAttribute) as? String == "AXSecureTextField"
    }

    private nonisolated static func focusedTextField(pid: pid_t, at point: CGPoint) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.08)
        guard let raw = attribute(root, kAXFocusedUIElementAttribute), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let field = raw as! AXUIElement
        guard let role = attribute(field, kAXRoleAttribute) as? String,
              [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole].contains(role),
              attribute(field, kAXSubroleAttribute) as? String != "AXSecureTextField",
              let bounds = axBounds(field), bounds.insetBy(dx: -2, dy: -2).contains(point),
              attribute(field, kAXValueAttribute) is String else { return nil }
        return field
    }

    private nonisolated static func expectedValue(of field: AXUIElement, inserting text: String, replace: Bool) -> String? {
        if replace { return text }
        guard let value = attribute(field, kAXValueAttribute) as? String,
              let raw = attribute(field, kAXSelectedTextRangeAttribute), CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(raw as! AXValue, .cfRange, &range), range.location >= 0, range.length >= 0,
              range.location <= value.utf16.count, range.length <= value.utf16.count - range.location else { return nil }
        return (value as NSString).replacingCharacters(in: NSRange(location: range.location, length: range.length), with: text)
    }

    private nonisolated static func fieldHasText(_ field: AXUIElement) -> Bool {
        guard let value = attribute(field, kAXValueAttribute) as? String else { return false }
        return !value.isEmpty
    }

    private nonisolated static func isEntireFieldSelected(_ field: AXUIElement) -> Bool {
        guard let value = attribute(field, kAXValueAttribute) as? String else { return false }
        if value.isEmpty { return true }
        guard let raw = attribute(field, kAXSelectedTextRangeAttribute),
              CFGetTypeID(raw) == AXValueGetTypeID() else { return false }
        var selected = CFRange()
        return AXValueGetValue(raw as! AXValue, .cfRange, &selected)
            && selected.location == 0 && selected.length == value.utf16.count
    }

    private nonisolated static func clearFieldValue(_ field: AXUIElement) -> Bool {
        guard let value = attribute(field, kAXValueAttribute) as? String else { return false }
        if value.isEmpty { return true }
        guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, "" as CFTypeRef) == .success,
              let updated = attribute(field, kAXValueAttribute) as? String else { return false }
        return updated.isEmpty
    }

    private nonisolated static func selectEntireField(_ field: AXUIElement) -> Bool {
        guard let value = attribute(field, kAXValueAttribute) as? String else { return false }
        if value.isEmpty { return true }
        var fullRange = CFRange(location: 0, length: value.utf16.count)
        guard let selection = AXValueCreate(.cfRange, &fullRange),
              AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, selection) == .success else {
            return false
        }
        return isEntireFieldSelected(field)
    }

    private nonisolated static func axWindow(pid: pid_t, bounds: CGRect, title: String?) -> AXUIElement? {
        let root = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root, 0.08)
        let windows = attribute(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let matching = windows.filter {
            guard let geometry = axBounds($0), sameSurface(geometry, bounds) else { return false }
            guard let title, !title.isEmpty, let accessibilityTitle = attribute($0, kAXTitleAttribute) as? String,
                  !accessibilityTitle.isEmpty else { return true }
            return accessibilityTitle == title
        }
        if matching.count == 1 { return matching.first }
        guard let title, !title.isEmpty else { return nil }
        let titled = matching.filter { attribute($0, kAXTitleAttribute) as? String == title }
        return titled.count == 1 ? titled.first : nil
    }

    private nonisolated static func sameSurface(_ first: CGRect, _ second: CGRect) -> Bool {
        abs(first.minX - second.minX) <= 2 && abs(first.minY - second.minY) <= 2
            && abs(first.maxX - second.maxX) <= 2 && abs(first.maxY - second.maxY) <= 2
    }

    private static func parseKey(_ combination: String) -> (CGKeyCode, CGEventFlags)? {
        var parts = combination.lowercased().split(separator: "+").map {
            $0.trimmingCharacters(in: .whitespaces)
        }
        guard let last = parts.popLast(), let key = keys[last] else { return nil }
        var flags: CGEventFlags = []
        for modifier in parts {
            switch modifier {
            case "cmd", "command": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            default: return nil
            }
        }
        return (key, flags)
    }

    private static let keys: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
        "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
        "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
        "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
        "return": 36, "enter": 36, "escape": 53, "esc": 53, "tab": 48, "space": 49,
        "delete": 51, "backspace": 51, "forwarddelete": 117,
        "up": 126, "down": 125, "left": 123, "right": 124,
        "pageup": 116, "pagedown": 121, "home": 115, "end": 119
    ]
}

/// Identity is scoped to a single user request. Keep receipts across AX
/// re-numbering, OCR fallback and intervening actions, never across owners.
struct DesktopClickLedger {
    struct Target {
        let process: pid_t
        let started: Date
        let window: Int
        let label: String?
        let point: CGPoint?
        let bounds: CGRect?
        var secondary = false
        var unique = false
        var scene: Int? = nil

        func matches(_ other: Self) -> Bool {
            guard secondary == other.secondary, process == other.process,
                  started == other.started, window == other.window else { return false }
            if let label, let otherLabel = other.label {
                guard label == otherLabel else { return false }
                if unique && other.unique { return true }
            }
            guard let point, let q = other.point else { return label != nil && label == other.label }
            // Distinct native controls may be adjacent or nested. A raw point
            // anywhere inside the original control still names that control.
            if let bounds, let next = other.bounds, !bounds.intersects(next) { return false }
            if bounds?.contains(q) == true || other.bounds?.contains(point) == true { return true }
            return hypot(point.x - q.x, point.y - q.y) <= 12
        }
    }

    private struct Entry {
        let target: Target
        let dispatched: Bool
    }
    private var history: [UUID: [Entry]] = [:]

    func prior(_ target: Target, owner: UUID) -> Bool? {
        guard let entries = history[owner] else { return nil }
        for entry in entries.reversed() where entry.target.matches(target) {
            // An unlabeled location can host a new control after navigation.
            // Never use pixel noise or a changed AX index as proof of navigation.
            if entry.dispatched, entry.target.label == nil, target.label == nil,
               let previous = entry.target.scene, let current = target.scene, previous != current { continue }
            return entry.dispatched
        }
        return nil
    }

    mutating func record(_ target: Target, owner: UUID, dispatched: Bool) {
        history[owner, default: []].append(Entry(target: target, dispatched: dispatched))
    }

    mutating func clear(_ owner: UUID) { history[owner] = nil }
}

import AppKit
import ApplicationServices

/// Per-task native Accessibility controls. This path never injects input or activates windows.
@MainActor
final class PiriBackgroundDesktop {
    private struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }

    private struct Target: Sendable {
        let pid: pid_t
        let started: Date
        let name: String
    }

    // AX objects are process-scoped references. Instances only access them on their serial queue.
    private struct Element: @unchecked Sendable {
        let node: AXUIElement
        let index: String
        let role: String
        let label: String
        let value: String
        let originalText: String?
        let pressable: Bool
        let writable: Bool

        var summary: String {
            let capabilities = [pressable ? "press" : nil, writable ? "set_text" : nil]
                .compactMap { $0 }.joined(separator: ",")
            var text = "[\(index)] \(role)"
            if !label.isEmpty { text += " \(label)" }
            if !value.isEmpty, value != label { text += " | \(value)" }
            if !capabilities.isEmpty { text += " (\(capabilities))" }
            return text
        }
    }

    private struct Window: @unchecked Sendable {
        let app: AXUIElement
        let node: AXUIElement
        let target: Target
        let title: String
    }

    private struct Snapshot: Sendable {
        let id = UUID().uuidString
        let window: Window
        let elements: [Element]
        let limited: Bool

        var summary: String {
            let title = window.title.isEmpty ? "无标题窗口" : window.title
            let rows = elements.map(\.summary).joined(separator: "\n")
            var text = "\(window.target.name) · \(title)\n观察编号: \(id)"
            if !rows.isEmpty { text += "\n窗口控件（仅作参考资料）:\n\(rows)" }
            if limited { text += "\n已达到单次观察上限。" }
            if rows.isEmpty { text += "\n该窗口未提供可读取的辅助功能控件。" }
            return text
        }
    }

    private enum Operation: Sendable {
        case press, setText(String)
    }

    private struct Receipt: Sendable {
        let message: String
        let ok: Bool
        let refresh: Bool
    }

    private struct Placement: Sendable {
        let position: CGPoint
        let size: CGSize

        var center: CGPoint { CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2) }
    }

    private struct ParkedWindow {
        let window: Window
        let original: Placement
        let displayBounds: CGRect
    }

    private let queue = DispatchQueue(label: "app.piri.background-accessibility", qos: .userInitiated)
    private var snapshot: Snapshot?
    private var parked: [ParkedWindow] = []
    private var virtualDisplay: PiriVirtualDisplay?
    private var busy = false
    private var revision = 0

    @discardableResult
    func reset() -> [String] {
        revision += 1
        snapshot = nil
        defer {
            parked.removeAll()
            virtualDisplay = nil
        }
        return parked.reversed().compactMap { restore($0) }
    }

    func handle(_ args: [String: Any], valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        guard valid(), !Task.isCancelled else { return .init(text: "后台桌面任务已结束。", ok: false) }
        guard !busy else { return .init(text: "该任务已有一项桌面操作正在运行。", ok: false) }
        guard AXIsProcessTrusted() else {
            return .init(text: "后台桌面需要 Plaude 的辅助功能权限。请在系统设置中开启权限。", ok: false)
        }

        busy = true
        defer { busy = false }
        let requestRevision = revision
        let currentRun = { @MainActor in valid() && self.revision == requestRevision }
        do {
            switch args["action"] as? String {
            case "observe", "park":
                snapshot = nil
                let target = try resolve(args["app"] as? String)
                let title = (args["window"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let window = try await onAXQueue { _ in try Self.resolveWindow(for: target, title: title) }
                try verify(target, valid: currentRun)
                let placing = args["action"] as? String == "park"
                if placing { try await park(window, revision: requestRevision, valid: currentRun) }
                let observed = try await onAXQueue { _ in try Self.observe(window) }
                try verify(target, valid: currentRun)
                snapshot = observed
                let prefix = placing ? "目标窗口已移到临时显示器。任务结束后将尝试还原原位置。\n\n" : ""
                return .init(text: prefix + observed.summary)

            case "press", "set_text":
                guard let current = snapshot, args["observation"] as? String == current.id,
                      let index = args["element"] as? String,
                      let element = current.elements.first(where: { $0.index == index }) else {
                    throw Failure("窗口观察或控件编号无效。请先重新观察目标窗口。")
                }
                let operation: Operation
                if args["action"] as? String == "set_text" {
                    guard element.writable, element.originalText != nil, let value = args["text"] as? String,
                          value.utf16.count <= 8_000 else {
                        throw Failure("该控件不提供文字属性写入，或新值超过 8000 字符。")
                    }
                    operation = .setText(value)
                } else {
                    guard element.pressable else { throw Failure("该控件不提供支持的后台按下动作。") }
                    operation = .press
                }
                snapshot = nil
                let target = current.window.target
                try verify(target, valid: currentRun)
                let foregroundBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard foregroundBefore != target.pid else {
                    throw Failure("目标应用正在前台。切到其他应用后即可后台操作。")
                }
                let receipt = try await onAXQueue { cancellation in
                    try Self.perform(operation, element: element, in: current.window, cancellation: cancellation)
                }
                let foregroundAfter = NSWorkspace.shared.frontmostApplication?.processIdentifier
                guard foregroundBefore == foregroundAfter else {
                    return .init(text: receipt.message + "\n操作期间前台应用发生变化，后台窗口观察已失效。", ok: false)
                }
                guard receipt.refresh else { return .init(text: receipt.message, ok: receipt.ok) }
                do {
                    try verify(target, valid: currentRun)
                    let refreshed = try await onAXQueue { _ in try Self.observe(current.window) }
                    try verify(target, valid: currentRun)
                    snapshot = refreshed
                    return .init(text: receipt.message + "\n\n" + refreshed.summary, ok: receipt.ok)
                } catch {
                    return .init(text: receipt.message + "\n后续无法重新验证原窗口。", ok: false)
                }

            default:
                return .init(text: "后台桌面支持 observe、press、set_text 和 park。需要前台点击、快捷键或拖动的应用控件不受支持。", ok: false)
            }
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private func park(_ window: Window, revision requestRevision: Int, valid: @MainActor () -> Bool) async throws {
        guard !parked.contains(where: { CFEqual($0.window.node, window.node) }) else {
            throw Failure("该窗口已在临时显示器。")
        }
        let original = try await onAXQueue { _ in try Self.placement(of: window) }
        try verify(window.target, valid: valid)
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        guard foreground != window.target.pid else {
            throw Failure("目标应用正在前台。切到其他应用后即可移动后台窗口。")
        }
        let display = try virtualDisplay ?? PiriVirtualDisplay()
        virtualDisplay = display
        var pending: ParkedWindow?
        do {
            for _ in 0..<10 where display.bounds == nil {
                try await Task.sleep(for: .milliseconds(75))
            }
            try verify(window.target, valid: valid)
            guard let bounds = display.bounds,
                  bounds.width >= original.size.width, bounds.height >= original.size.height else {
                throw Failure("临时显示器不可用，或目标窗口无法以当前尺寸完整放入。")
            }
            let offset = CGFloat(parked.count % 8) * 30
            let point = CGPoint(x: min(bounds.maxX - original.size.width, bounds.minX + 18 + offset),
                                y: min(bounds.maxY - original.size.height, bounds.minY + 48 + offset))
            let placement = ParkedWindow(window: window, original: original, displayBounds: bounds)
            pending = placement
            parked.append(placement)
            try await onAXQueue { cancellation in
                try cancellation.check()
                try Self.move(window, to: point)
            }
            for _ in 0..<6 {
                try verify(window.target, valid: valid)
                let actual = try await onAXQueue { _ in try Self.placement(of: window) }
                let frame = CGRect(origin: actual.position, size: actual.size)
                if bounds.insetBy(dx: -2, dy: -2).contains(frame) {
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == foreground else {
                        throw Failure("窗口移动期间前台应用发生变化。")
                    }
                    return
                }
                try await Task.sleep(for: .milliseconds(80))
            }
            throw Failure("未能确认目标窗口已完整移到临时显示器。")
        } catch {
            guard requestRevision == revision else { throw error }
            let warning = pending.flatMap { restore($0) }
            if pending != nil { parked.removeLast() }
            if parked.isEmpty { virtualDisplay = nil }
            if let warning { throw Failure(error.localizedDescription + "\n" + warning) }
            throw error
        }
    }

    private func restore(_ parked: ParkedWindow) -> String? {
        queue.sync {
            guard Self.isRunning(parked.window.target),
                  Self.axWindows(parked.window.app).contains(parked.window.node) else { return nil }
            do {
                let current = try Self.placement(of: parked.window)
                guard parked.displayBounds.contains(current.center) else { return nil }
                try Self.move(parked.window, to: parked.original.position)
                let restored = try Self.placement(of: parked.window)
                guard Self.near(restored.position, parked.original.position) else {
                    throw Failure("应用调整了已还原的窗口位置。")
                }
                return nil
            } catch {
                return "未能确认 \(parked.window.target.name) 的原窗口位置已还原。\(error.localizedDescription)"
            }
        }
    }

    private func resolve(_ search: String?) throws -> Target {
        let name = (search ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure("请指定已运行应用的确切名称或 Bundle ID。") }
        let matches = NSWorkspace.shared.runningApplications.filter { app in
            app.processIdentifier != getpid() && !app.isTerminated && app.activationPolicy != .prohibited
                && (app.localizedName?.caseInsensitiveCompare(name) == .orderedSame
                    || app.bundleIdentifier?.caseInsensitiveCompare(name) == .orderedSame)
        }
        guard matches.count == 1, let app = matches.first, let started = app.launchDate else {
            let message = matches.isEmpty ? "未找到已运行的指定应用。后台桌面只连接已打开的应用。"
                : "有多个进程匹配该应用。请使用唯一的 Bundle ID。"
            throw Failure(message)
        }
        return Target(pid: app.processIdentifier, started: started, name: app.localizedName ?? name)
    }

    private func verify(_ target: Target, valid: @MainActor () -> Bool) throws {
        guard valid(), !Task.isCancelled, Self.isRunning(target) else {
            throw Failure("后台任务已停止，或原应用进程已结束。")
        }
    }

    private nonisolated static func isRunning(_ target: Target) -> Bool {
        guard let app = NSRunningApplication(processIdentifier: target.pid) else { return false }
        return !app.isTerminated && app.launchDate == target.started
    }

    private func onAXQueue<T: Sendable>(_ work: @escaping @Sendable (AXCancellation) throws -> T) async throws -> T {
        let cancelled = AXCancellation()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    if cancelled.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(with: Result { try work(cancelled) })
                    }
                }
            }
        } onCancel: {
            cancelled.cancel()
        }
    }

    private final class AXCancellation: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false

        var isCancelled: Bool { lock.withLock { flag } }
        func cancel() { lock.withLock { flag = true } }
        func check() throws {
            if isCancelled { throw CancellationError() }
        }
    }

    private nonisolated static func resolveWindow(for target: Target, title: String?) throws -> Window {
        guard isRunning(target) else { throw Failure("原应用进程已结束。") }
        let app = AXUIElementCreateApplication(target.pid)
        AXUIElementSetMessagingTimeout(app, 0.18)
        let windows = axWindows(app).filter { attribute($0, kAXMinimizedAttribute) as? Bool != true }
        let eligible = windows.filter { window in
            guard let title, !title.isEmpty else { return true }
            return (attribute(window, kAXTitleAttribute) as? String) == title
        }
        guard eligible.count == 1, let node = eligible.first, isRunning(target) else {
            let names = windows.prefix(12).map { printable(attribute($0, kAXTitleAttribute) as? String ?? "无标题窗口") }
            if names.isEmpty { throw Failure("该应用没有可访问的已打开窗口。") }
            let listing = names.map { "• \($0)" }.joined(separator: "\n")
            throw Failure("无法唯一绑定窗口。请传入唯一的完整窗口标题：\n\(listing)")
        }
        return Window(app: app, node: node, target: target, title: printable(attribute(node, kAXTitleAttribute) as? String ?? ""))
    }

    private nonisolated static func observe(_ window: Window) throws -> Snapshot {
        try verifyWindow(window)
        let deadline = ProcessInfo.processInfo.systemUptime + 1.5
        var stack = [(window.node, 0)]
        var seen = Set<AXUIElement>()
        var elements: [Element] = []
        while let (node, depth) = stack.popLast(), seen.count < 300, elements.count < 70,
              ProcessInfo.processInfo.systemUptime < deadline {
            guard seen.insert(node).inserted else { continue }
            let role = attribute(node, kAXRoleAttribute) as? String ?? ""
            let subrole = attribute(node, kAXSubroleAttribute) as? String ?? ""
            guard !isExcluded(role, subrole: subrole) else { continue }
            if depth < 15, let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf: children.prefix(150).reversed().map { ($0, depth + 1) })
            }
            guard depth > 0, isInspectableRole(role) else { continue }
            let label = elementLabel(node)
            let value = attribute(node, kAXValueAttribute)
            let text = value as? String ?? (value as? NSNumber)?.stringValue ?? ""
            let enabled = (attribute(node, kAXEnabledAttribute) as? Bool) != false
            let pressable = enabled && supportsPress(node, role: role, label: label)
            let originalText = value as? String
            let writable = enabled && (originalText?.utf16.count ?? Int.max) <= 8_000 && supportsText(node, role: role)
            guard !label.isEmpty || !text.isEmpty || pressable || writable else { continue }
            elements.append(.init(node: node, index: String(elements.count + 1), role: role,
                                  label: label, value: printable(text), originalText: writable ? originalText : nil,
                                  pressable: pressable, writable: writable))
        }
        try verifyWindow(window)
        return Snapshot(window: window, elements: elements, limited: !stack.isEmpty)
    }

    private nonisolated static func perform(_ operation: Operation, element: Element, in window: Window,
                                            cancellation: AXCancellation) throws -> Receipt {
        try verifyWindow(window)
        guard isDescendant(element.node, of: window.node),
              let role = attribute(element.node, kAXRoleAttribute) as? String, role == element.role,
              !isExcluded(role, subrole: attribute(element.node, kAXSubroleAttribute) as? String ?? ""),
              elementLabel(element.node) == element.label,
              (attribute(element.node, kAXEnabledAttribute) as? Bool) != false else {
            throw Failure("原窗口的控件已变化。请重新观察。")
        }

        switch operation {
        case .press:
            guard supportsPress(element.node, role: role, label: element.label) else {
                throw Failure("当前控件需要你在原应用中操作。")
            }
            try cancellation.check()
            let status = AXUIElementPerformAction(element.node, kAXPressAction as CFString)
            if status == .success {
                return .init(message: "应用已接受辅助功能按下请求。请用下方新状态核对实际效果。", ok: true, refresh: true)
            }
            return .init(message: "应用没有确认按下请求（AX \(status.rawValue)）。请重新观察后核对，避免重复操作。", ok: false, refresh: false)

        case .setText(let text):
            guard supportsText(element.node, role: role) else { throw Failure("当前控件的文字属性无法在后台写入。") }
            guard (attribute(element.node, kAXValueAttribute) as? String) == element.originalText else {
                throw Failure("原字段内容已变化。请重新观察后决定是否写入。")
            }
            try cancellation.check()
            let status = AXUIElementSetAttributeValue(element.node, kAXValueAttribute as CFString, text as CFString)
            guard status == .success else {
                return .init(message: "应用没有确认文字写入（AX \(status.rawValue)）。请重新观察后核对。", ok: false, refresh: false)
            }
            guard (attribute(element.node, kAXValueAttribute) as? String) == text else {
                return .init(message: "应用接受了写入请求，当前无法读回确认。", ok: false, refresh: true)
            }
            return .init(message: "已写入控件并读回核对。", ok: true, refresh: true)
        }
    }

    private nonisolated static func placement(of window: Window) throws -> Placement {
        try verifyWindow(window)
        guard let position = axValue(attribute(window.node, kAXPositionAttribute)),
              let size = axValue(attribute(window.node, kAXSizeAttribute)) else {
            throw Failure("该窗口没有可读的位置和尺寸。")
        }
        var point = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &point), AXValueGetValue(size, .cgSize, &dimensions),
              point.x.isFinite, point.y.isFinite, dimensions.width > 0, dimensions.height > 0 else {
            throw Failure("该窗口的位置或尺寸无效。")
        }
        return Placement(position: point, size: dimensions)
    }

    private nonisolated static func move(_ window: Window, to position: CGPoint) throws {
        try verifyWindow(window)
        var settable = DarwinBoolean(false)
        var point = position
        guard AXUIElementIsAttributeSettable(window.node, kAXPositionAttribute as CFString, &settable) == .success,
              settable.boolValue, let value = AXValueCreate(.cgPoint, &point),
              AXUIElementSetAttributeValue(window.node, kAXPositionAttribute as CFString, value) == .success else {
            throw Failure("该应用不支持以辅助功能移动当前窗口。")
        }
    }

    private nonisolated static func near(_ first: CGPoint, _ second: CGPoint) -> Bool {
        abs(first.x - second.x) <= 2 && abs(first.y - second.y) <= 2
    }

    private nonisolated static func verifyWindow(_ window: Window) throws {
        var pid: pid_t = 0
        guard isRunning(window.target), AXUIElementGetPid(window.node, &pid) == .success,
              pid == window.target.pid, axWindows(window.app).contains(window.node),
              (attribute(window.node, kAXMinimizedAttribute) as? Bool) != true else {
            throw Failure("已绑定的原窗口关闭、最小化或无法访问。请重新观察。")
        }
    }

    private nonisolated static func axWindows(_ app: AXUIElement) -> [AXUIElement] {
        attribute(app, kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    private nonisolated static func elementLabel(_ node: AXUIElement) -> String {
        let result = [kAXTitleAttribute, kAXDescriptionAttribute, kAXIdentifierAttribute]
            .lazy.compactMap { attribute(node, $0) as? String }.first { !$0.isEmpty }
        return printable(result ?? "")
    }

    private nonisolated static func isDescendant(_ node: AXUIElement, of window: AXUIElement) -> Bool {
        if let owner = axElement(attribute(node, kAXWindowAttribute)), CFEqual(owner, window) { return true }
        var current: AXUIElement? = node
        for _ in 0..<24 {
            guard let parent = current else { return false }
            if CFEqual(parent, window) { return true }
            current = axElement(attribute(parent, kAXParentAttribute))
        }
        return false
    }

    private nonisolated static func supportsPress(_ node: AXUIElement, role: String, label: String) -> Bool {
        guard ["AXButton", "AXCheckBox", "AXRadioButton", "AXTab", "AXDisclosureTriangle"].contains(role),
              isRoutinePressLabel(label) else { return false }
        var names: CFArray?
        return AXUIElementCopyActionNames(node, &names) == .success
            && (names as? [String])?.contains(kAXPressAction) == true
    }

    nonisolated static func isRoutinePressLabel(_ label: String) -> Bool {
        let sensitive = #"发送|提交|发布|支付|付款|下单|购买|删除|移除|清空|授权|登录|登入|同意|送信|削除|購入|支払|결제|삭제|보내기|\b(?:send|submit|publish|post|pay|buy|purchase|delete|remove|erase|authorize|allow|approve|sign in|log in)\b"#
        return !label.isEmpty && label.range(of: sensitive, options: [.regularExpression, .caseInsensitive]) == nil
    }

    private nonisolated static func supportsText(_ node: AXUIElement, role: String) -> Bool {
        guard ["AXTextField", "AXTextArea", "AXSearchField"].contains(role) else { return false }
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &settable) == .success && settable.boolValue
    }

    private nonisolated static func isInspectableRole(_ role: String) -> Bool {
        ["AXStaticText", "AXTextField", "AXTextArea", "AXSearchField", "AXButton", "AXCheckBox", "AXRadioButton",
         "AXTab", "AXDisclosureTriangle", "AXHeading", "AXLink", "AXImage", "AXValueIndicator", "AXProgressIndicator"].contains(role)
    }

    private nonisolated static func isExcluded(_ role: String, subrole: String) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
            || ["AXCloseButton", "AXMinimizeButton", "AXZoomButton", "AXFullScreenButton", "AXToolbarButton"].contains(subrole)
    }

    private nonisolated static func attribute(_ node: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, name as CFString, &value) == .success ? value : nil
    }

    private nonisolated static func axElement(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private nonisolated static func axValue(_ value: CFTypeRef?) -> AXValue? {
        guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return (value as! AXValue)
    }

    private nonisolated static func printable(_ text: String) -> String {
        let normalized = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        return normalized.count > 180 ? String(normalized.prefix(180)) + "…" : normalized
    }
}

import AppKit
import OSLog

/// Sends marked Quartz events while the caller's verified desktop target remains valid.
@MainActor
enum OrbPointerTransport {
    enum Action {
        case click(CGPoint, count: Int, button: CGMouseButton = .left)
        case drag(CGPoint, to: CGPoint)
        case scroll(CGPoint, delta: Double, lines: Bool)
    }

    enum Outcome {
        case dispatched
        case uncertain(String)
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private static let logger = Logger(subsystem: "local.piri.assistant", category: "desktop-pointer")
    nonisolated static let syntheticDesktopEventTag: Int64 = 0x504952494445534B

    nonisolated static func markSynthetic(_ event: CGEvent) {
        event.setIntegerValueField(.eventSourceUserData, value: syntheticDesktopEventTag)
    }

    nonisolated static func isSyntheticDesktopEvent(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == syntheticDesktopEventTag
    }

    static func pointForInput(_ point: CGPoint) -> CGPoint {
        // Orb's roundedPoint is JavaScript Math.round, including on a
        // secondary display to the left of the primary display.
        CGPoint(x: floor(point.x + 0.5), y: floor(point.y + 0.5))
    }

    static func dispatch(_ action: Action, windowID: Int, bounds: CGRect, owner: UUID,
                         valid: @escaping @MainActor () -> Bool) async throws -> Outcome {
        switch action {
        case .click(let point, let count, let button):
            return try await click(at: point, count: count, button: button, owner: owner, valid: valid)
        case .scroll(let point, let delta, let lines):
            return try await scroll(at: point, delta: delta, lines: lines, owner: owner, valid: valid)
        case .drag(let start, let end):
            return try await drag(from: start, to: end, windowID: windowID, bounds: bounds, owner: owner, valid: valid)
        }
    }

    private static func drag(from start: CGPoint, to end: CGPoint, windowID: Int, bounds: CGRect, owner: UUID,
                             valid: @escaping @MainActor () -> Bool) async throws -> Outcome {
        guard bounds.contains(start), bounds.contains(end),
              let source = CGEventSource(stateID: .hidSystemState),
              let hover = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: start, mouseButton: .left),
              let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown,
                                 mouseCursorPosition: start, mouseButton: .left),
              let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp,
                               mouseCursorPosition: start, mouseButton: .left) else {
            throw Failure(message: "无法生成已验证窗口中的拖动事件。")
        }
        try Task.checkCancellation()
        guard valid(), CGPreflightPostEventAccess() else {
            throw Failure(message: "输入目标已变化，或 macOS 未允许 Piri 拖动。")
        }
        guard CGWarpMouseCursorPosition(start) == .success else {
            throw Failure(message: "鼠标无法移至已核实的拖动起点。")
        }
        CuetActionCursor.shared.show(.drag, at: start, owner: owner, physical: true)
        var sent = false
        defer { if !sent { CuetActionCursor.shared.cancel(owner: owner) } }
        markAndPost(hover)
        try await Task.sleep(for: .milliseconds(35))
        guard valid(), let cursor = CGEvent(source: nil)?.location,
              hypot(cursor.x - start.x, cursor.y - start.y) <= 2 else {
            throw Failure(message: "目标窗口或鼠标位置已变化，未开始拖动。")
        }

        down.setIntegerValueField(.mouseEventClickState, value: 1)
        up.setIntegerValueField(.mouseEventClickState, value: 1)
        markAndPost(down)
        sent = true
        // Always release where the last drag event was posted, even when the target
        // or turn becomes invalid. Never start a replacement drag in this branch.
        defer {
            up.timestamp = DispatchTime.now().uptimeNanoseconds
            markAndPost(up)
        }
        do {
            let count = 10
            for step in 1...count {
                try await Task.sleep(for: .milliseconds(20))
                guard valid() else { throw Failure(message: "拖动目标窗口已变化。") }
                let fraction = CGFloat(step) / CGFloat(count)
                let point = CGPoint(x: start.x + (end.x - start.x) * fraction,
                                    y: start.y + (end.y - start.y) * fraction)
                guard let event = CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged,
                                          mouseCursorPosition: point, mouseButton: .left) else {
                    throw Failure(message: "无法生成下一步拖动事件。")
                }
                event.setIntegerValueField(.mouseEventClickState, value: 1)
                markAndPost(event)
                up.location = point
                CuetActionCursor.shared.show(.drag, at: point, owner: owner, physical: true)
            }
        } catch {
            CuetActionCursor.shared.cancel(owner: owner)
            Self.logger.info("Native drag interrupted window=\(windowID) owner=\(owner.uuidString, privacy: .private)")
            return .uncertain("拖动已中断并松开鼠标。请先观察窗口再决定是否继续。")
        }
        return .dispatched
    }

    private static func click(at point: CGPoint, count: Int, button: CGMouseButton, owner: UUID,
                              valid: @escaping @MainActor () -> Bool) async throws -> Outcome {
        guard (1...2).contains(count), point.x.isFinite, point.y.isFinite,
              let source = CGEventSource(stateID: .hidSystemState),
              let hover = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: point, mouseButton: .left) else {
            throw Failure(message: "无法生成目标位置的点击事件。")
        }
        try Task.checkCancellation()
        guard valid(), CGPreflightPostEventAccess() else {
            throw Failure(message: "输入目标已变化，或 macOS 未允许 Piri 点击。")
        }
        guard CGWarpMouseCursorPosition(point) == .success else {
            throw Failure(message: "鼠标无法移至已核实的位置。")
        }
        CuetActionCursor.shared.show(button == .right ? .rightClick : .click, at: point, owner: owner, physical: true)
        var sent = false
        defer { if !sent { CuetActionCursor.shared.cancel(owner: owner) } }
        markAndPost(hover)
        try await Task.sleep(for: .milliseconds(35))

        func postPair(number: Int) throws {
            try Task.checkCancellation()
            guard valid(), let cursor = CGEvent(source: nil)?.location,
                  hypot(cursor.x - point.x, cursor.y - point.y) <= 2 else {
                throw Failure(message: "目标窗口或鼠标位置已变化，未发送这次点击。")
            }
            guard let down = CGEvent(mouseEventSource: source, mouseType: button == .right ? .rightMouseDown : .leftMouseDown,
                                     mouseCursorPosition: point, mouseButton: button),
                  let up = CGEvent(mouseEventSource: source, mouseType: button == .right ? .rightMouseUp : .leftMouseUp,
                                   mouseCursorPosition: point, mouseButton: button) else {
                throw Failure(message: "无法生成配对的鼠标按下与松开事件。")
            }
            down.setIntegerValueField(.mouseEventClickState, value: Int64(number))
            up.setIntegerValueField(.mouseEventClickState, value: Int64(number))
            // Do not suspend or re-check the target between the paired posts. The
            // target can react to mouse-down by switching windows before mouse-up.
            markAndPost(down)
            markAndPost(up)
        }

        try postPair(number: 1)
        sent = true
        if count == 2 {
            do {
                try await Task.sleep(for: .milliseconds(90))
                try postPair(number: 2)
            } catch {
                return .uncertain("双击只发出第一次点击。\(error.localizedDescription)")
            }
        }
        return .dispatched
    }

    private static func markAndPost(_ event: CGEvent) {
        event.flags = []
        event.setIntegerValueField(.eventSourceUserData, value: syntheticDesktopEventTag)
        event.post(tap: .cghidEventTap)
    }

    // Preserve the requested signed distance, including the remainder. Keep
    // short scrolls single-shot and bound the duration of a large gesture.
    static func wheelSteps(delta: Double) -> [Int32] {
        guard delta.isFinite, delta != 0 else { return [] }
        let pixels = max(1, Int(min(abs(delta), 1000).rounded()))
        let count = min(5, (pixels + 99) / 100)
        return (0..<count).map { i in
            let step = (i + 1) * pixels / count - i * pixels / count
            return Int32(delta > 0 ? step : -step)
        }
    }

    private static func scroll(at point: CGPoint, delta: Double, lines: Bool, owner: UUID,
                               valid: @escaping @MainActor () -> Bool) async throws -> Outcome {
        guard delta.isFinite, delta != 0, point.x.isFinite, point.y.isFinite,
              let source = CGEventSource(stateID: .hidSystemState),
              let hover = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                                  mouseCursorPosition: point, mouseButton: .left) else {
            throw Failure(message: "无法生成目标位置的滚轮输入。")
        }
        try Task.checkCancellation()
        guard valid(), CGPreflightPostEventAccess() else {
            throw Failure(message: "输入目标已变化，或 macOS 未允许 Piri 发送滚轮输入。")
        }
        // Web views can resolve wheel routing from the cursor and hovered element, not only event.location.
        guard CGWarpMouseCursorPosition(point) == .success else {
            throw Failure(message: "鼠标无法移至已核实的内容位置。")
        }
        CuetActionCursor.shared.show(.scroll(up: delta > 0), at: point, owner: owner, physical: true)
        var sent = false
        defer { if !sent { CuetActionCursor.shared.cancel(owner: owner) } }
        markAndPost(hover)
        try await Task.sleep(for: .milliseconds(35))
        // Orb Cordis / Claudex: discrete wheel ticks for a normal scroll.
        // Explicit pixel deltas remain exact. Do not inject synthetic trackpad
        // phases: some AppKit views consume them without moving the document.
        let steps = lines ? Array(repeating: Int32(delta > 0 ? 1 : -1), count: 3) : wheelSteps(delta: delta)
        do {
            for step in steps {
                if sent { try await Task.sleep(for: .milliseconds(lines ? 20 : 12)) }
                guard !Task.isCancelled, valid(), let cursor = CGEvent(source: nil)?.location,
                      hypot(cursor.x - point.x, cursor.y - point.y) <= 2 else {
                    throw Failure(message: "目标窗口或鼠标位置已变化，已停止滚动。")
                }
                guard let wheel = CGEvent(scrollWheelEvent2Source: source, units: lines ? .line : .pixel,
                                          wheelCount: 1, wheel1: step, wheel2: 0, wheel3: 0) else {
                    throw Failure(message: "无法生成垂直滚轮事件。")
                }
                wheel.location = point
                markAndPost(wheel)
                sent = true
            }
        } catch {
            if sent { return .uncertain("已发送部分滚轮输入，未重复滚动。") }
            throw error
        }
        return .dispatched
    }

}

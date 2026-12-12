import AppKit
import CoreGraphics
import ScreenCaptureKit
import Vision

/// NetEase 3's player is drawn in a CEF view without an AX slider. Its real seek bar reveals the
/// current time and duration on hover. Calibrate from the current window and verify with that clock.
@MainActor
enum PiriNetEaseTimeline {
    private enum Failure: LocalizedError {
        case recording, input, window, clock, position

        var errorDescription: String? {
            switch self {
            case .recording: "读取网易云进度需要屏幕录制权限。"
            case .input: "无法操作网易云的进度条。"
            case .window: "无法确认网易云当前播放器窗口。"
            case .clock: "无法读到网易云当前歌曲的进度。"
            case .position: "网易云未确认跳转到指定时间。"
            }
        }
    }

    static func seek(_ operation: PiriMediaOperation, in app: NSRunningApplication,
                     paused: @escaping @MainActor () -> Bool?,
                     valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard CGPreflightScreenCaptureAccess() else { throw Failure.recording }
        guard CGPreflightPostEventAccess() else { throw Failure.input }
        let pid = app.processIdentifier
        let window = try await Window.find(pid: pid)
        guard valid() else { throw CancellationError() }
        guard let pointer = CGEvent(source: nil)?.location else { throw Failure.input }
        let active = NSWorkspace.shared.frontmostApplication
        let lease = InputLease(originalApp: active, target: app, originalPoint: pointer)
        defer { lease.restore() }
        if active?.processIdentifier != pid {
            guard app.activate() else { throw Failure.window }
            for _ in 0..<6 {
                try await PiriDesktopMedia.wait(.milliseconds(40), valid: valid)
                if lease.active { break }
            }
        }
        guard valid(), lease.active else { throw Failure.window }

        let inactiveFrame = try await window.capture()
        guard let divider = await Task.detached(priority: .userInitiated, operation: {
            inactiveFrame.dividerRow()
        }).value else { throw Failure.clock }
        // The line sits just under the footer divider. Move over its center, and require a readable
        // player time and progress knob before any click is sent to this window.
        let hover = inactiveFrame.point(xFraction: 0.5, row: divider + 2 * inactiveFrame.scale)
        guard valid(), lease.canMove, window.topmost(at: hover) else { throw Failure.window }
        try lease.move(to: hover)
        try await PiriDesktopMedia.wait(.milliseconds(110), valid: valid)
        let original = try await timeline(in: window, lease: lease, valid: valid)
        let target = try PiriDesktopMedia.targetPosition(operation, position: original.position, duration: original.duration)
        guard let originalPaused = paused() else { throw Failure.window }
        if abs(target - original.position) < 0.5 {
            return .init(title: nil, position: original.position, isPaused: originalPaused)
        }

        // The player's elapsed label displays whole seconds by rounding down. Aim into the
        // requested second instead of at its boundary, where a fractional screen point can round back.
        let targetFraction = min(0.9995, max(0.0005, (target + 0.5) / original.duration))
        let point = original.frame.point(xFraction: targetFraction, row: original.barRow)
        guard valid(), lease.canMove, window.topmost(at: point) else { throw Failure.window }
        try lease.move(to: point)
        guard valid(), lease.canMove, window.topmost(at: point) else { throw Failure.window }
        try lease.click(at: point)
        try await PiriDesktopMedia.wait(.milliseconds(100), valid: valid)

        let updated = try await timeline(in: window, lease: lease, valid: valid)
        guard updated.duration == original.duration, original.isSameTrack(as: updated), abs(updated.position - target) <= 1,
              let currentPaused = paused(), currentPaused == originalPaused else { throw Failure.position }
        return .init(title: nil, position: updated.position, isPaused: currentPaused)
    }

    private static func timeline(in window: Window, lease: InputLease,
                                 valid: @escaping @MainActor () -> Bool) async throws -> Timeline {
        for attempt in 0..<3 {
            guard valid(), lease.canMove, window.unchanged else { throw Failure.window }
            if attempt > 0 { try await PiriDesktopMedia.wait(.milliseconds(75), valid: valid) }
            let frame = try await window.capture()
            if let read = await Task.detached(priority: .userInitiated, operation: { frame.timeline() }).value { return read }
        }
        throw Failure.clock
    }

    private final class InputLease {
        let originalApp: NSRunningApplication?
        let target: NSRunningApplication
        let originalPoint: CGPoint
        var cursorPoint: CGPoint?

        init(originalApp: NSRunningApplication?, target: NSRunningApplication, originalPoint: CGPoint) {
            self.originalApp = originalApp
            self.target = target
            self.originalPoint = originalPoint
        }

        var active: Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier }

        var canMove: Bool {
            guard active, let cursor = CGEvent(source: nil)?.location else { return false }
            let expected = cursorPoint ?? originalPoint
            return hypot(cursor.x - expected.x, cursor.y - expected.y) <= 2
        }

        func move(to point: CGPoint) throws {
            guard let event = CGEvent(mouseEventSource: CGEventSource(stateID: .privateState), mouseType: .mouseMoved,
                                      mouseCursorPosition: point, mouseButton: .left),
                  CGWarpMouseCursorPosition(point) == .success else { throw Failure.input }
            cursorPoint = point
            event.post(tap: .cghidEventTap)
        }

        func click(at point: CGPoint) throws {
            let source = CGEventSource(stateID: .privateState)
            guard let down = CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
                  let up = CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else {
                throw Failure.input
            }
            down.setIntegerValueField(.mouseEventClickState, value: 1)
            up.setIntegerValueField(.mouseEventClickState, value: 1)
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }

        func restore() {
            guard active else { return }
            guard canMove else { return }
            if cursorPoint != nil { _ = CGWarpMouseCursorPosition(originalPoint) }
            if let originalApp, originalApp.processIdentifier != target.processIdentifier, !originalApp.isTerminated {
                _ = originalApp.activate()
            }
        }
    }

    @MainActor private struct Window {
        let target: SCWindow
        let pid: pid_t
        let bounds: CGRect

        static func find(pid: pid_t) async throws -> Window {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard let top = visibleWindows().first(where: { $0.pid == pid && $0.layer == 0 && $0.bounds.width >= 600 && $0.bounds.height >= 300 }),
                  let target = content.windows.first(where: {
                      $0.windowID == top.id && $0.owningApplication?.processID == pid && $0.frame == top.bounds
                  }) else { throw Failure.window }
            return Window(target: target, pid: pid, bounds: top.bounds)
        }

        var unchanged: Bool { Self.visibleWindows().contains { $0.pid == pid && $0.id == target.windowID && $0.bounds == bounds } }

        func topmost(at point: CGPoint) -> Bool {
            let cursorLayer = Int(CGWindowLevelForKey(.cursorWindow))
            let haloWindow = DesktopWindowFeedback.visibleWindowID
            guard bounds.contains(point), let first = Self.visibleWindows().first(where: {
                Int($0.id) != haloWindow && $0.bounds.contains(point) && $0.layer >= 0 && $0.layer < cursorLayer
            }) else { return false }
            return first.pid == pid && first.id == target.windowID && first.bounds == bounds
        }

        func capture() async throws -> Frame {
            guard unchanged else { throw Failure.window }
            let configuration = SCStreamConfiguration()
            let scale = min(2, 3600 / bounds.width)
            configuration.width = Int((bounds.width * scale).rounded())
            configuration.height = Int((bounds.height * scale).rounded())
            configuration.ignoreShadowsSingleWindow = true
            configuration.ignoreGlobalClipSingleWindow = true
            if #available(macOS 14.2, *) { configuration.includeChildWindows = false }
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: target), configuration: configuration)
            let footerHeight = Int(145 * scale)
            guard unchanged, image.height > footerHeight,
                  let footer = image.cropping(to: CGRect(x: 0, y: image.height - footerHeight,
                                                         width: image.width, height: footerHeight)) else { throw Failure.window }
            return Frame(image: footer, bounds: bounds)
        }

        private struct Identity {
            let id: CGWindowID
            let pid: pid_t
            let layer: Int
            let bounds: CGRect
        }

        private static func visibleWindows() -> [Identity] {
            let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return rows.compactMap { row in
                guard let pid = row[kCGWindowOwnerPID as String] as? Int32, let id = row[kCGWindowNumber as String] as? CGWindowID,
                      let layer = row[kCGWindowLayer as String] as? Int, let raw = row[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: raw), (row[kCGWindowAlpha as String] as? Double ?? 1) > 0.03 else { return nil }
                return Identity(id: id, pid: pid, layer: layer, bounds: bounds)
            }
        }
    }

    private struct Timeline: Sendable {
        let frame: Frame
        let position: Double
        let duration: Double
        let barRow: Double
        let trackFingerprint: [Int]

        func isSameTrack(as other: Self) -> Bool {
            guard !trackFingerprint.isEmpty, trackFingerprint.count == other.trackFingerprint.count else { return false }
            let delta = zip(trackFingerprint, other.trackFingerprint).reduce(0) { $0 + abs($1.0 - $1.1) }
            return delta <= trackFingerprint.count * 12
        }
    }

    private struct Frame: Sendable {
        let image: CGImage
        let bounds: CGRect

        var scale: Double { Double(image.width) / bounds.width }

        func point(xFraction: Double, row: Double) -> CGPoint {
            CGPoint(x: bounds.minX + xFraction * bounds.width, y: bounds.maxY - (Double(image.height) - row) / scale)
        }

        func dividerRow() -> Double? {
            guard let pixels = Pixels(image) else { return nil }
            let start = max(2, image.height - Int((94 * scale).rounded()))
            let end = image.height - Int((70 * scale).rounded())
            guard start < end else { return nil }
            let columns = (2...18).map { image.width * $0 / 20 }
            let rows = (start..<end).compactMap { row -> (Int, Int)? in
                let edges = columns.map { pixels.difference(x: $0, y: row, previousRow: row - 1) }.sorted()
                let baseline = edges[edges.count / 4]
                return baseline > 3 ? (row, baseline) : nil
            }
            return rows.max(by: { $0.1 < $1.1 }).map { Double($0.0) }
        }

        func timeline() -> Timeline? {
            guard let pixels = Pixels(image), let divider = dividerRow(),
                  let knob = pixels.knob(around: divider, scale: scale) else { return nil }
            let top = max(0, Int(knob.y - 40 * scale))
            let bottom = min(image.height, Int(knob.y - 16 * scale))
            let center = min(Double(image.width) - 53 * scale, max(53 * scale, knob.x))
            let left = max(0, Int(center - 61 * scale))
            let right = min(image.width, Int(center + 61 * scale))
            guard top < bottom, left < right,
                  let strip = image.cropping(to: CGRect(x: left, y: top, width: right - left, height: bottom - top)),
                  let clockImage = Self.clockImage(strip) else {
                return nil
            }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .fast
            request.usesLanguageCorrection = false
            request.recognitionLanguages = ["en-US"]
            guard (try? VNImageRequestHandler(cgImage: clockImage).perform([request])) != nil else { return nil }
            for text in request.results ?? [] {
                guard let value = text.topCandidates(1).first?.string,
                      let match = value.wholeMatch(of: #/\s*(\d{1,3}:\d{2}(?::\d{2})?)\s*[/|I1]\s*(\d{1,3}:\d{2}(?::\d{2})?)\s*/#),
                      let position = PiriDesktopMedia.seconds(String(match.1)), let duration = PiriDesktopMedia.seconds(String(match.2)),
                      duration > 0, position <= duration else { continue }
                // The hover label follows the real progress knob. Its bounding box must be near
                // the point predicted by the player's two times, accounting for clamping at the edges.
                let x = position / duration * Double(image.width)
                let label = Double(left) + text.boundingBox.midX * Double(right - left)
                guard abs(x - label) <= max(95 * scale, Double(image.width) / duration * 2),
                      abs(x - knob.x) <= max(8 * scale, Double(image.width) / duration * 1.7) else { continue }
                return Timeline(frame: self, position: position, duration: duration, barRow: knob.y,
                                trackFingerprint: pixels.trackFingerprint(scale: scale))
            }
            return nil
        }

        private static func clockImage(_ image: CGImage) -> CGImage? {
            let width = image.width * 3, height = image.height * 3
            guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else {
                return nil
            }
            let rect = CGRect(x: 0, y: 0, width: width, height: height)
            canvas.interpolationQuality = .high
            canvas.draw(image, in: rect)
            canvas.setBlendMode(.difference)
            canvas.setFillColor(gray: 1, alpha: 1)
            canvas.fill(rect)
            return canvas.makeImage()
        }
    }

    private struct Pixels {
        let bytes: [UInt8]
        let width: Int
        let height: Int

        init?(_ image: CGImage) {
            let width = image.width, height = image.height
            guard let canvas = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                         space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = canvas.data else { return nil }
            canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            self.width = width
            self.height = height
            bytes = Array(UnsafeRawBufferPointer(start: data, count: width * height * 4))
        }

        func difference(x: Int, y: Int, previousRow: Int) -> Int {
            let current = (y * width + x) * 4, previous = (previousRow * width + x) * 4
            return (0..<3).reduce(0) { $0 + abs(Int(bytes[current + $1]) - Int(bytes[previous + $1])) }
        }

        func trackFingerprint(scale: Double) -> [Int] {
            // Sample stationary cover and leading text pixels only, below the hovered timeline.
            let rows = stride(from: 21, through: 59, by: 3).map { height - Int(Double($0) * scale) }
            let columns = stride(from: 10, through: 112, by: 3).map { Int(Double($0) * scale) }
            return rows.flatMap { y in
                columns.map { x in
                    let index = (y * width + x) * 4
                    return (Int(bytes[index]) + Int(bytes[index + 1]) + Int(bytes[index + 2])) / 3
                }
            }
        }

        func knob(around divider: Double, scale: Double) -> CGPoint? {
            let minY = max(0, Int(divider - 9 * scale)), maxY = min(height, Int(divider + 13 * scale))
            guard minY < maxY else { return nil }
            var candidates: [(x: Int, y: Int, length: Int)] = []
            let minLength = Int((7 * scale).rounded())
            let maxLength = Int((21 * scale).rounded())
            for y in minY..<maxY {
                var start: Int?
                for x in 0...width {
                    let i = (y * width + x) * 4
                    if x < width, min(bytes[i], bytes[i + 1], bytes[i + 2]) >= 220 {
                        if start == nil { start = x }
                    } else if let origin = start {
                        let length = x - origin
                        if (minLength...maxLength).contains(length) { candidates.append(((origin + x) / 2, y, length)) }
                        start = nil
                    }
                }
            }
            guard let largest = candidates.max(by: { $0.length < $1.length }) else { return nil }
            let around = candidates.filter { abs($0.x - largest.x) <= Int(3 * scale) }.map(\.y)
            guard let first = around.min(), let last = around.max(), last - first >= Int(5 * scale) else { return nil }
            return CGPoint(x: Double(largest.x), y: Double(first + last) / 2)
        }
    }
}

import AppKit
import ApplicationServices

/// System-wide playback controls from macOS’s own Now Playing menu.
@MainActor
enum PiriSystemNowPlaying {
    struct Track: Equatable {
        let title: String
        let artist: String?
        let playing: Bool
    }

    private static let menuID = "com.apple.menuextra.now-playing"
    private static let controlCenter = "com.apple.controlcenter"
    private static let menuAgent = "com.apple.MenuBarAgent"
    private static var reading = false

    static func parse(_ value: String, playing: Bool) -> Track? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 400,
              seconds(text) == nil
        else { return nil }
        // The system accessibility label combines title, artist and optional
        // album. Keep commas inside the title, and use the localized last
        // title/artist boundary before the optional album.
        let header = text.range(of: " – ", options: .backwards).map {
            String(text[..<$0.lowerBound])
        } ?? text
        let separators = [", ", "、", "，"].compactMap { header.range(of: $0, options: .backwards) }
        guard let separator = separators.max(by: { $0.lowerBound < $1.lowerBound }) else {
            return .init(title: text, artist: nil, playing: playing)
        }
        let title = header[..<separator.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let artist = header[separator.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !artist.isEmpty else { return .init(title: text, artist: nil, playing: playing) }
        return .init(title: title, artist: artist, playing: playing)
    }

    static func reply(_ track: Track?, language: String?) -> PiToolResult {
        guard let track else {
            let message = switch language {
            case "英语", "en": "I couldn't read the current track from macOS Now Playing."
            case "日语", "ja": "Macの「再生中」から曲を確認できなかった。"
            default: "没能从 macOS「正在播放」读到曲目，暂时无法确认。"
            }
            return .init(text: message, ok: false)
        }
        let message = switch language {
        case "英语", "en":
            (track.playing ? "Playing" : "Paused") + ": “\(track.title)”" + (track.artist.map { " by " + $0 } ?? "") + "."
        case "日语", "ja":
            (track.playing ? "再生中：" : "一時停止中：") + (track.artist.map { $0 + "の" } ?? "") + "「\(track.title)」。"
        default:
            (track.playing ? "正在播放" : "暂停的是") + "《\(track.title)》" + (track.artist.map { "，歌手是" + $0 } ?? "") + "。"
        }
        return .init(text: message)
    }

    enum Transport: Equatable {
        case pause, resume, next, previous, seek(Double), skip(Double)

        init?(_ arguments: [String: Any]) {
            switch arguments["action"] as? String {
            case "play": self = .resume
            case "next": self = .next
            case "previous": self = .previous
            default:
                switch PiriMediaOperation(arguments) {
                case .pause?: self = .pause
                case .resume?: self = .resume
                case .seek(let seconds)?: self = .seek(seconds)
                case .skip(let seconds)?: self = .skip(seconds)
                default: return nil
                }
            }
        }

        var button: String? {
            switch self {
            case .pause: "pause.fill"
            case .resume: "play.fill"
            case .next: "forward.fill"
            case .previous: "backward.fill"
            case .seek, .skip: nil
            }
        }

        func verified(before: Track?, after: Track?, afterPlaying: Bool, beforePosition: Double?, afterPosition: Double?,
                      destination: Double?) -> Bool {
            switch self {
            case .pause: return !afterPlaying
            case .resume: return afterPlaying
            case .next, .previous:
                guard let before, let after else { return false }
                if before.title != after.title || before.artist != after.artist { return true }
                // Some players restart the current track on Previous.
                if case .previous = self, let beforePosition, let afterPosition {
                    return beforePosition >= 4 && afterPosition <= 2
                }
                return false
            case .seek, .skip:
                guard let destination, let beforePosition, let afterPosition,
                      abs(afterPosition - beforePosition) >= 0.9 else { return false }
                if let before, let after, before.title != after.title || before.artist != after.artist { return false }
                return abs(destination - afterPosition) <= 1.5
            }
        }
    }

    struct Timeline {
        let elapsed: Double
        let remaining: Double
        let min: Double
        let max: Double
        let value: Double

        var duration: Double { elapsed + remaining }

        func value(for seconds: Double) -> Double? {
            guard elapsed >= 0, remaining >= 0, duration.isFinite, duration > 1,
                  min.isFinite, max.isFinite, value.isFinite, max > min, value >= min, value <= max,
                  seconds.isFinite else { return nil }
            // Only use a numeric slider whose live position corroborates the
            // displayed time. Never assume an unlabelled slider uses seconds.
            let position = (value - min) / (max - min) * duration
            guard abs(position - elapsed) <= 2 else { return nil }
            return min + (max - min) * Swift.min(duration, Swift.max(0, seconds)) / duration
        }
    }

    static func seconds(_ text: String) -> Double? {
        let cleaned = text.replacingOccurrences(of: #"[\p{Cf}\s]"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "−", with: "-")
        let parts = cleaned.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count),
              cleaned.range(of: #"^[+-]?\d{1,3}(?::\d{2}){1,2}$"#, options: .regularExpression) != nil,
              let leading = Double(parts[0]) else { return nil }
        let trailing = parts.dropFirst().compactMap { Double($0) }
        guard trailing.count == parts.count - 1, trailing.allSatisfy({ $0 < 60 }) else { return nil }
        let total = trailing.reduce(abs(leading)) { $0 * 60 + $1 }
        return cleaned.hasPrefix("-") ? -total : total
    }

    private struct Row {
        let window: AXUIElement
        let track: Track?
        let playing: Bool
        let controls: [String: AXUIElement]
        let slider: AXUIElement?
        let elapsed: Double?
        let remaining: Double?

        @MainActor func timeline() -> Timeline? {
            guard let slider, let elapsed, let remaining,
                  let minimum = PiriSystemNowPlaying.attr(slider, kAXMinValueAttribute) as? NSNumber,
                  let maximum = PiriSystemNowPlaying.attr(slider, kAXMaxValueAttribute) as? NSNumber,
                  let value = PiriSystemNowPlaying.attr(slider, kAXValueAttribute) as? NSNumber,
                  [minimum, maximum, value].allSatisfy({ CFGetTypeID($0) != CFBooleanGetTypeID() })
            else { return nil }
            return .init(elapsed: elapsed, remaining: remaining, min: minimum.doubleValue,
                         max: maximum.doubleValue, value: value.doubleValue)
        }
    }

    static func snapshot(valid: @escaping @MainActor () -> Bool) async -> Track? {
        await withRow(valid: valid) { _, row in row.track }
    }

    static func perform(_ action: Transport, language: String?, valid: @escaping @MainActor () -> Bool) async -> PiToolResult {
        let result: PiToolResult? = await withRow(valid: valid) { center, row in
            let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
            @MainActor func currentRow() -> Row? {
                guard valid(), !Task.isCancelled, owner == NSWorkspace.shared.frontmostApplication?.processIdentifier,
                      let current = record(in: windows(center)), CFEqual(current.window, row.window) else { return nil }
                return current
            }
            guard let before = currentRow() else { return nil }
            func success(_ text: String, performed: Bool = false) -> PiToolResult {
                .init(text: text, evidence: performed ? .verified : nil)
            }
            func failure(_ text: String, mayHaveActed: Bool = false) -> PiToolResult {
                .init(text: text, ok: false, evidence: mayHaveActed ? .uncertain : nil)
            }
            if action == .pause && !before.playing { return success("当前媒体已经暂停。") }
            if action == .resume && before.playing { return success("当前媒体已经在播放。") }
            var destination: Double?
            let sent: AXError
            switch action {
            case .seek(let amount), .skip(let amount):
                guard let slider = before.slider, let timeline = before.timeline() else {
                    return failure("当前媒体没有可核实的系统进度条，未调整播放位置。")
                }
                var settable = DarwinBoolean(false)
                let target = action == .seek(amount) ? amount : timeline.elapsed + amount
                guard AXUIElementIsAttributeSettable(slider, kAXValueAttribute as CFString, &settable) == .success,
                      settable.boolValue, let value = timeline.value(for: target) else {
                    return failure("当前媒体的系统进度条不可直接调节，未调整播放位置。")
                }
                destination = min(timeline.duration, max(0, target))
                guard let destination, abs(destination - timeline.elapsed) > 1 else {
                    return success("当前播放位置已在目标附近。")
                }
                sent = AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: value))
            default:
                guard let id = action.button, let button = before.controls[id],
                      attr(button, kAXEnabledAttribute) as? Bool == true else {
                    return failure("当前媒体未提供可用的系统播放控制，未执行操作。")
                }
                sent = AXUIElementPerformAction(button, kAXPressAction as CFString)
            }
            // AX may time out after the application has accepted the action.
            // Never press again: a duplicate press could skip a second track.
            guard sent == .success else {
                return failure("未能确认系统已执行播放操作。没有自动重试，请勿用其他方式重复执行同一操作。", mayHaveActed: true)
            }
            for _ in 0..<18 {
                try? await Task.sleep(for: .milliseconds(60))
                guard let after = currentRow() else { break }
                guard action.verified(before: before.track, after: after.track, afterPlaying: after.playing,
                                      beforePosition: before.elapsed, afterPosition: after.elapsed,
                                      destination: destination) else { continue }
                switch action {
                case .pause: return success("已暂停。", performed: true)
                case .resume: return success("已继续播放。", performed: true)
                case .next, .previous:
                    if let track = after.track, track != before.track {
                        var result = reply(track, language: language)
                        result.evidence = .verified
                        return result
                    }
                    return success("已回到当前曲目的开头。", performed: true)
                case .seek, .skip:
                    let time = Int(after.elapsed ?? 0)
                    return success("已跳到 \(time / 60):\(String(format: "%02d", time % 60))。", performed: true)
                }
            }
            return failure("已发出系统播放操作，但没能核实结果。没有自动重试，请勿重复执行同一操作。", mayHaveActed: true)
        }
        return result ?? .init(text: "未能从 macOS「正在播放」找到可用控制，未执行操作。", ok: false)
    }

    private static func withRow<T>(
        valid: @escaping @MainActor () -> Bool,
        use: @MainActor (AXUIElement, Row) async -> T?
    ) async -> T? {
        guard valid(), !Task.isCancelled, !reading, AXIsProcessTrusted(), let center = root(controlCenter) else { return nil }
        reading = true
        defer { reading = false }
        let initial = windows(center)
        if !initial.isEmpty {
            // Respect a system panel the user has already opened.
            guard let row = record(in: initial) else { return nil }
            return await use(center, row)
        }
        guard let menu = [root(menuAgent), center].compactMap({ $0 }).compactMap({ item(in: $0) }).first,
              valid(), !Task.isCancelled, windows(center).isEmpty,
              AXUIElementPerformAction(menu, kAXPressAction as CFString) == .success else { return nil }
        let owner = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var ownedWindow: AXUIElement?
        defer {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
               let ownedWindow, let current = record(in: windows(center)), CFEqual(ownedWindow, current.window) {
                _ = AXUIElementPerformAction(menu, kAXPressAction as CFString)
            }
        }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(45))
            guard valid(), !Task.isCancelled,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == owner else { return nil }
            if let row = record(in: windows(center)) {
                ownedWindow = row.window
                if let result = await use(center, row) { return result }
            }
        }
        return nil
    }

    private static func root(_ bundle: String) -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first,
              !app.isTerminated else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.15)
        return root
    }

    private static func attr(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success else { return nil }
        return value
    }

    private static func text(_ node: AXUIElement, _ key: String) -> String {
        attr(node, key) as? String ?? ""
    }

    private static func windows(_ root: AXUIElement) -> [AXUIElement] {
        attr(root, kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    private static func children(_ root: AXUIElement) -> [AXUIElement] {
        attr(root, kAXChildrenAttribute) as? [AXUIElement] ?? []
    }

    private static func item(in root: AXUIElement) -> AXUIElement? {
        func find(_ node: AXUIElement, depth: Int) -> AXUIElement? {
            if text(node, kAXIdentifierAttribute) == menuID { return node }
            guard depth > 0 else { return nil }
            for child in children(node).prefix(32) {
                if let match = find(child, depth: depth - 1) { return match }
            }
            return nil
        }
        for key in ["AXExtrasMenuBar", kAXMenuBarAttribute] {
            guard let bar = attr(root, key), CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
            if let found = find(unsafeBitCast(bar, to: AXUIElement.self), depth: 4) { return found }
        }
        return nil
    }

    private static func record(in windows: [AXUIElement]) -> Row? {
        func mediaRow(_ root: AXUIElement, window: AXUIElement, depth: Int) -> Row? {
            let nodes = Array(children(root).prefix(18))
            var controls: [String: AXUIElement] = [:]
            for node in nodes where text(node, kAXRoleAttribute) == kAXButtonRole {
                let id = text(node, kAXIdentifierAttribute)
                if ["pause.fill", "play.fill", "forward.fill", "backward.fill"].contains(id) {
                    guard controls[id] == nil else { return nil }
                    controls[id] = node
                }
            }
            let pause = controls["pause.fill"] != nil
            let play = controls["play.fill"] != nil
            if pause != play, controls["forward.fill"] != nil || controls["backward.fill"] != nil {
                let labels = nodes.filter { text($0, kAXRoleAttribute) == kAXStaticTextRole }
                    .map { text($0, kAXValueAttribute) }
                let titles = labels.compactMap { parse($0, playing: pause) }
                let times = labels.compactMap(seconds)
                let sliders = nodes.filter { text($0, kAXRoleAttribute) == kAXSliderRole }
                return .init(window: window, track: titles.count == 1 ? titles[0] : nil, playing: pause,
                             controls: controls, slider: sliders.count == 1 ? sliders[0] : nil,
                             elapsed: times.count == 2 && times[0] >= 0 && times[1] <= 0 ? times[0] : nil,
                             remaining: times.count == 2 && times[0] >= 0 && times[1] <= 0 ? -times[1] : nil)
            }
            guard depth > 0 else { return nil }
            for child in nodes {
                guard [kAXGroupRole, kAXWindowRole, "AXPopover"].contains(text(child, kAXRoleAttribute)) else { continue }
                if let row = mediaRow(child, window: window, depth: depth - 1) { return row }
            }
            return nil
        }
        let rows = windows.prefix(3).compactMap { mediaRow($0, window: $0, depth: 4) }
        return rows.count == 1 ? rows[0] : nil
    }
}

import AppKit
import CoreFoundation
import OSLog

enum PiriMediaOperation: Equatable, Sendable {
    case status, pause, resume, seek(Double), skip(Double)

    init?(_ arguments: [String: Any]) {
        switch arguments["action"] as? String {
        case "status": self = .status
        case "pause": self = .pause
        case "resume": self = .resume
        case "seek", "skip":
            guard let value = arguments["seconds"] as? NSNumber,
                  CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite else { return nil }
            let seconds = value.doubleValue
            if arguments["action"] as? String == "seek" {
                guard seconds >= 0 else { return nil }
                self = .seek(seconds)
            } else {
                guard seconds != 0 else { return nil }
                self = .skip(seconds)
            }
        default: return nil
        }
    }

    var arguments: [String: Any] {
        switch self {
        case .status: ["action": "status"]
        case .pause: ["action": "pause"]
        case .resume: ["action": "resume"]
        case .seek(let seconds): ["action": "seek", "seconds": seconds]
        case .skip(let seconds): ["action": "skip", "seconds": seconds]
        }
    }
}

struct PiriMediaReceipt: Sendable {
    enum MetadataNote: Sendable {
        case screenRecordingRequired, windowUnavailable, unreadable
    }

    let title: String?
    let position: Double?
    let isPaused: Bool?
    var desktopPlayback: PiriDesktopPlayback? = nil
    var metadataNote: MetadataNote? = nil
}

@MainActor
enum PiriCurrentMedia {
    private static let log = Logger(subsystem: "local.piri.assistant", category: "CurrentMedia")

    enum Target: String {
        case current, netease
        case bilibiliDesktop = "bilibili_desktop"
        case bilibiliEgo = "bilibili_ego"
        case appleMusic = "apple_music"

        var label: String {
            switch self {
            case .current: "当前播放器"
            case .netease: "网易云音乐"
            case .bilibiliDesktop: "哔哩哔哩"
            case .bilibiliEgo: "Ego 中的哔哩哔哩"
            case .appleMusic: "Apple Music"
            }
        }

        @MainActor static func identify(_ app: NSRunningApplication) -> Self? {
            if PiriEgoMedia.supports(app) { return .bilibiliEgo }
            if PiriMusicRouting.player(forBundleID: app.bundleIdentifier) == .apple { return .appleMusic }
            guard PiriDesktopMedia.supports(app) else { return nil }
            return PiriMusicRouting.player(forBundleID: app.bundleIdentifier) == .netEase ? .netease : .bilibiliDesktop
        }
    }

    struct Failure: LocalizedError {
        let errorDescription: String?

        init(_ message: String) { errorDescription = message }
    }

    static var foreground: NSRunningApplication? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        return app
    }

    static func quickOperation(for text: String) -> PiriMediaOperation? {
        let punctuation = CharacterSet(charactersIn: "。！？!?.,，")
        let text = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(punctuation))
            .replacingOccurrences(of: #"^(?:请帮我|帮我|请|please\s+)\s*|吧$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^把?(?:视频|进度条?|这首歌)\s*"#, with: "", options: .regularExpression)
        switch text {
        case "暂停", "暂停一下", "暂停视频", "pause", "pause the video", "一時停止して": return .pause
        case "继续", "继续视频", "继续播放视频", "resume", "resume the video", "再開して": return .resume
        case "快进", "快进一下", "fast forward", "早送りして": return .skip(15)
        case "快退", "快退一下", "rewind", "巻き戻して": return .skip(-15)
        default: break
        }
        if let command = captures(#"^(?:跳转到|跳到|定位到|调到|快进到|快退到|seek to|jump to|skip to)\s*(.+)$"#, text),
           let seconds = duration(command[0]) { return .seek(seconds) }
        if let command = captures(#"^(快进|往前跳|快退|后退|倒退|往回跳|fast forward|skip forward|skip back|rewind)\s*(.+)$"#, text),
           let seconds = duration(command[1]), seconds > 0 {
            let backward = ["快退", "后退", "倒退", "往回跳", "skip back", "rewind"].contains(command[0])
            return .skip(backward ? -seconds : seconds)
        }
        return nil
    }

    static func namedQuickOperation(for text: String, foreground: NSRunningApplication?) -> (Target, PiriMediaOperation)? {
        let text = text.folding(options: [.widthInsensitive, .caseInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lead = #"^(?:请\s*|帮我\s*)*(?:在\s*|让\s*|用\s*)?"#
        let tail = #"\s*(?:里|中|上)?[，,]?\s*(.+)$"#
        let patterns: [(Target, String)] = [
            (.netease, #"网易云(?:音乐)?(?:桌面[端版]|客户端)?"#),
            (.bilibiliDesktop, #"(?:哔哩哔哩|bilibili|b\s*站)(?:桌面[端版]|客户端)"#),
            (.bilibiliEgo, #"ego\s*(?:浏览器)?\s*(?:里|中|上)?(?:的)?\s*(?:哔哩哔哩|bilibili|b\s*站)"#)
        ]
        for (target, name) in patterns {
            if let parts = captures(lead + name + tail, text), let operation = quickOperation(for: parts[0]) {
                return (target, operation)
            }
        }
        if let foreground, let target = Target.identify(foreground), [.bilibiliDesktop, .bilibiliEgo].contains(target),
           let parts = captures(lead + #"(?:哔哩哔哩|bilibili|b\s*站)"# + tail, text),
           let operation = quickOperation(for: parts[0]) { return (.current, operation) }
        return nil
    }

    private static func duration(_ text: String) -> Double? {
        if text.last == "半" {
            let minutes = text.dropLast()
            if (minutes.hasSuffix("分") || minutes.hasSuffix("分钟")), let value = duration(String(minutes)) {
                return value + 30
            }
        }
        if let parts = captures(#"^([0-9]{1,5}):([0-9]{2})(?::([0-9]{2}))?$"#, text),
           let first = Int(parts[0]), let second = Int(parts[1]), second < 60 {
            if let third = Int(parts[2]) { return third < 60 ? Double(first * 3600 + second * 60 + third) : nil }
            return Double(first * 60 + second)
        }
        let count = #"([0-9]{1,5}|[零〇一二两兩三四五六七八九十]{1,3})"#
        let grammar = #"^(?:"# + count + #"\s*(?:个?小时|hours?|hrs?)\s*)?(?:"# + count
            + #"\s*(?:分钟|分|minutes?|mins?)\s*)?(?:"# + count + #"\s*(?:秒钟|秒|seconds?|secs?)\s*)?$"#
        guard let parts = captures(grammar, text), parts.contains(where: { !$0.isEmpty }) else { return nil }
        let numbers = parts.map { $0.isEmpty ? 0 : integer($0) }
        guard let hours = numbers[0], let minutes = numbers[1], let seconds = numbers[2] else { return nil }
        return Double(hours * 3600 + minutes * 60 + seconds)
    }

    private static func integer(_ input: String) -> Int? {
        let text = input.count > 1 && (input.first == "零" || input.first == "〇") ? String(input.dropFirst()) : input
        if let number = Int(text) { return number }
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "兩": 2,
                                         "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        if text.count == 1, let digit = text.first, let number = digits[digit] { return number }
        let parts = text.split(separator: "十", omittingEmptySubsequences: false)
        guard parts.count == 2, parts[0].count <= 1, parts[1].count <= 1 else { return nil }
        let tens = parts[0].isEmpty ? 1 : parts[0].first.flatMap { digits[$0] }
        let units = parts[1].isEmpty ? 0 : parts[1].first.flatMap { digits[$0] }
        guard let tens, let units, tens > 0 else { return nil }
        return tens * 10 + units
    }

    private static func captures(_ pattern: String, _ text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { index in
            Range(match.range(at: index), in: text).map { String(text[$0]) } ?? ""
        }
    }

    static func application(for target: Target, foreground: NSRunningApplication?) throws -> NSRunningApplication {
        if let foreground, !foreground.isTerminated,
           let frontTarget = Target.identify(foreground), target == .current || target == frontTarget {
            if target == .current, let live = Self.foreground, live.processIdentifier != foreground.processIdentifier {
                throw Failure("前台播放器已切换，请重试。")
            }
            return foreground
        }
        if target == .current { throw Failure("当前没有可控制的播放器。") }
        let candidates = NSWorkspace.shared.runningApplications.filter { !$0.isTerminated && Target.identify($0) == target }
        guard let app = candidates.first else { throw Failure("\(target.label)当前没有打开。") }
        guard candidates.count == 1 else { throw Failure("请先切到要控制的\(target.label)窗口。") }
        return app
    }

    static func perform(_ operation: PiriMediaOperation, target: Target, foreground: NSRunningApplication?,
                        windowID: Int? = nil,
                        valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        let app = try application(for: target, foreground: foreground)
        let start = ProcessInfo.processInfo.systemUptime
        let receipt: PiriMediaReceipt
        if PiriEgoMedia.supports(app) {
            receipt = try await PiriEgoMedia.perform(operation, in: app, valid: valid)
        } else if PiriDesktopMedia.supports(app) {
            receipt = try await PiriDesktopMedia.perform(operation, in: app, windowID: windowID, valid: valid)
        } else {
            throw Failure("当前应用没有可控制的播放器。")
        }
        switch operation {
        case .pause where receipt.isPaused != true, .resume where receipt.isPaused != false:
            throw Failure("未能确认播放器的状态。")
        case .seek, .skip:
            guard let position = receipt.position, position.isFinite, position >= 0 else {
                throw Failure("未能确认跳转后的时间。")
            }
        default: break
        }
        let elapsed = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let action = operation.arguments["action"] as? String ?? "unknown"
        let provider = Target.identify(app)?.rawValue ?? "unknown"
        log.info("Confirmed media \(action, privacy: .public) on \(provider, privacy: .public) in \(elapsed) ms")
        return receipt
    }

    static func check(arguments: [String]) async throws {
        guard let target = arguments.first.flatMap(Target.init(rawValue:)), arguments.count >= 2 else {
            throw Failure("请提供播放器和测试操作。")
        }
        let front = foreground
        for text in arguments.dropFirst() {
            guard let operation = text == "status" ? .status : quickOperation(for: text) else {
                throw Failure("测试操作无法解析。")
            }
            let started = ProcessInfo.processInfo.systemUptime
            let receipt = try await perform(operation, target: target, foreground: front, valid: { true })
            let elapsed = Int((ProcessInfo.processInfo.systemUptime - started) * 1000)
            print("\(text) · \(summary(receipt, operation: operation, language: nil)) · \(elapsed) ms")
            fflush(stdout)
        }
    }

    static func summary(_ receipt: PiriMediaReceipt, operation: PiriMediaOperation, language: String?) -> String {
        let position = receipt.position.flatMap(time)
        switch (operation, language) {
        case (.pause, "英语"): return "Paused."
        case (.pause, "日语"): return "一時停止しました。"
        case (.pause, _): return "已暂停。"
        case (.resume, "英语"): return "Resumed."
        case (.resume, "日语"): return "再生を再開しました。"
        case (.resume, _): return "已继续播放。"
        case (.seek, "英语"), (.skip, "英语"): return position.map { "Skipped to \($0)." } ?? "Playback position changed."
        case (.seek, "日语"), (.skip, "日语"): return position.map { "\($0) に移動しました。" } ?? "再生位置を変更しました。"
        case (.seek, _), (.skip, _): return position.map { "已跳到 \($0)。" } ?? "已调整播放进度。"
        case (.status, _):
            let state: String?
            switch (receipt.isPaused, language) {
            case (true, "英语"): state = "Paused"
            case (false, "英语"): state = "Playing"
            case (true, "日语"): state = "一時停止中"
            case (false, "日语"): state = "再生中"
            case (true, _): state = "已暂停"
            case (false, _): state = "正在播放"
            case (nil, "英语"): state = "Playback state unconfirmed"
            case (nil, "日语"): state = "再生状態を確認できません"
            case (nil, _): state = "播放状态未能核实"
            }
            let note: String?
            switch (receipt.metadataNote, language) {
            case (.screenRecordingRequired, "英语"): note = "Screen Recording permission is needed to read the track and artist"
            case (.screenRecordingRequired, "日语"): note = "曲名とアーティストの読み取りには画面収録の許可が必要です"
            case (.screenRecordingRequired, _): note = "读取歌名和歌手需要屏幕录制权限"
            case (.windowUnavailable, "英语"): note = "The NetEase player window is unavailable"
            case (.windowUnavailable, "日语"): note = "NetEase のプレイヤーウィンドウを読み取れません"
            case (.windowUnavailable, _): note = "当前没有可读取歌名和歌手的网易云窗口"
            case (.unreadable, "英语"): note = "The track and artist could not be read from the player"
            case (.unreadable, "日语"): note = "プレイヤーから曲名とアーティストを読み取れませんでした"
            case (.unreadable, _): note = "播放器底栏暂未读出歌名和歌手"
            case (nil, _): note = nil
            }
            return [receipt.title, receipt.desktopPlayback?.track.artist, position, state, note]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    private static func time(_ seconds: Double) -> String? {
        guard seconds.isFinite, seconds >= 0, let value = Int(exactly: seconds.rounded()) else { return nil }
        let minute = value / 60
        let second = value % 60
        return minute >= 60 ? String(format: "%d:%02d:%02d", minute / 60, minute % 60, second)
            : String(format: "%d:%02d", minute, second)
    }
}

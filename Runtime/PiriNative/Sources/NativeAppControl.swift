import AppKit
import Carbon

@MainActor
final class NativeAppControl {
    struct Plan {
        fileprivate let action: Action
        fileprivate let app: Identity?
        fileprivate let process: ProcessIdentity?
        fileprivate let destination: String?
        fileprivate(set) var windowOperation: WindowOperation?
        fileprivate(set) var windowID: Int?

        var target: Target {
            app?.target ?? Target(name: "运行中的应用", bundleID: "", category: nil)
        }

        func musicDestinationChange(after receipt: Receipt) -> PiriMusicRouting.DestinationChange? {
            guard receipt.confirmed, let player = PiriMusicRouting.player(forBundleID: receipt.bundleID) else { return nil }
            if windowOperation != nil, action != .open { return nil }
            switch action {
            case .open, .activate:
                guard let application = receipt.application, !application.isTerminated,
                      PiriMusicRouting.player(forBundleID: application.bundleIdentifier) == player else { return nil }
                return .opened(player)
            case .quit where receipt.quitState?.isComplete == true:
                return .closed(player)
            default:
                return nil
            }
        }
    }

    struct Target {
        let name: String
        let bundleID: String
        let category: String?
    }

    struct Receipt {
        let text: String
        let application: NSRunningApplication?
        let target: Target
        let confirmed: Bool
        let quitState: QuitState?
        let fileURL: URL?

        var bundleID: String { target.bundleID }

        init(text: String, application: NSRunningApplication?, target: Target, confirmed: Bool,
             quitState: QuitState? = nil, fileURL: URL? = nil) {
            self.text = text
            self.application = application
            self.target = target
            self.confirmed = quitState?.isComplete ?? confirmed
            self.quitState = quitState
            self.fileURL = fileURL
        }
    }

    enum QuitState: String {
        case terminated
        case alreadyExited = "already_exited"
        case pending = "quit_pending"

        var isComplete: Bool { self != .pending }
    }

    fileprivate enum Action: String {
        case open
        case activate
        case quit
        case hide
        case reveal
        case createShortcut = "create_shortcut"
        case listRunning = "list_running"
    }

    fileprivate struct Identity {
        let url: URL
        let target: Target
        let fileID: NSObject?

        var bundleID: String { target.bundleID }
        var name: String { target.name }
    }

    fileprivate struct ProcessIdentity {
        let pid: pid_t
        let launchDate: Date?
    }

    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private let workspace = NSWorkspace.shared
    private let files = FileManager.default

    enum WindowOperation: Equatable {
        case maximize
        case resize(width: Int, height: Int)
        case move(x: Int, y: Int)
        case minimize
        case restore
    }

    struct WindowRequest {
        let appName: String?
        let openFirst: Bool
        let operation: WindowOperation
        let windowID: Int?

        init(appName: String?, openFirst: Bool, operation: WindowOperation, windowID: Int? = nil) {
            self.appName = appName
            self.openFirst = openFirst
            self.operation = operation
            self.windowID = windowID
        }
    }

    nonisolated static func maximizeRequest(_ text: String) -> WindowRequest? {
        guard let request = windowRequest(text), request.operation == .maximize else { return nil }
        return request
    }

    nonisolated static func windowRequest(_ text: String) -> WindowRequest? {
        var command = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "。！!.")))
        guard command.count <= 256,
              command.range(of: #"放大|最大化|最小化|還原|还原|恢復|恢复|調[整成到為]|调[整成到为]|移動|移动|移到|移至|\b(?:maximi[sz]e|minimi[sz]e|resize|move|restore|unminimi[sz]e)\b"#,
                            options: [.regularExpression, .caseInsensitive]) != nil,
              command.range(of: #"不要|不用|别|別|不必|全屏|全螢幕|全萤幕|网页|網頁|\b(?:don['’]t|do not|never|not|full[ -]?screen|browser tab)\b"#,
                            options: [.regularExpression, .caseInsensitive]) == nil else { return nil }

        let windowID: Int?
        if let selector = windowSelector.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) {
            let leftBracket = selector.range(withName: "leftBracket").location != NSNotFound
            let rightBracket = selector.range(withName: "rightBracket").location != NSNotFound
            guard leftBracket == rightBracket,
                  let suffix = Range(selector.range, in: command),
                  let digits = Range(selector.range(withName: "id"), in: command),
                  let id = UInt32(command[digits].folding(options: .widthInsensitive, locale: nil)), id > 0 else { return nil }
            windowID = Int(id)
            command = command[..<suffix.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            windowID = nil
        }

        if let standalone = standaloneWindowRequest(command, windowID: windowID) { return standalone }

        let fullRange = NSRange(command.startIndex..., in: command)
        for separator in windowRequestSeparators.matches(in: command, range: fullRange) {
            guard let split = Range(separator.range, in: command) else { continue }
            let tail = command[split.upperBound...].trimmingCharacters(in: .whitespaces)
            let explicitWindow = tail.replacingOccurrences(
                of: #"^(maximi[sz]e|minimi[sz]e|restore|unminimi[sz]e|resize|move)\s+it\b"#,
                with: "$1 the window", options: [.regularExpression, .caseInsensitive]
            )
            guard let window = standaloneWindowRequest(explicitWindow), window.appName == nil,
                  let app = standaloneOpenRequestName(String(command[..<split.lowerBound])) else { continue }
            return WindowRequest(appName: app, openFirst: true, operation: window.operation, windowID: windowID)
        }
        return nil
    }

    private enum WindowVerb {
        case maximize, resize, move, minimize, restore

        func operation(arguments: String?) -> WindowOperation? {
            switch self {
            case .maximize: return .maximize
            case .minimize: return .minimize
            case .restore: return .restore
            case .resize, .move:
                guard let arguments else { return nil }
                let value = arguments.folding(options: .widthInsensitive, locale: nil).replacingOccurrences(of: "−", with: "-")
                let coordinates = NativeAppControl.windowNumbers.matches(in: value, range: NSRange(value.startIndex..., in: value))
                    .compactMap { Range($0.range, in: value).flatMap { Int(value[$0]) } }
                guard coordinates.count == 2 else { return nil }
                let (first, second) = (coordinates[0], coordinates[1])
                switch self {
                case .resize where first > 0 && second > 0: return .resize(width: first, height: second)
                case .move: return .move(x: first, y: second)
                default: return nil
                }
            }
        }
    }

    private nonisolated static let windowNumbers = try! NSRegularExpression(pattern: #"[+-]?[0-9]+"#)

    private nonisolated static func standaloneWindowRequest(_ command: String, windowID: Int? = nil) -> WindowRequest? {
        for (verb, expression) in windowRequests {
            guard let match = expression.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) else { continue }
            let app = Range(match.range(withName: "app"), in: command).map { applicationName(String(command[$0])) }
            if let app, app.isEmpty || containsOpenContinuation(app) { continue }
            let arguments = Range(match.range(withName: "arguments"), in: command).map { String(command[$0]) }
            guard let operation = verb.operation(arguments: arguments) else { continue }
            return WindowRequest(appName: app, openFirst: false, operation: operation, windowID: windowID)
        }
        return nil
    }

    private nonisolated static let windowRequestSeparators = try! NSRegularExpression(
        pattern: #"\s*(?:[,，;；。]\s*(?:(?:然后|然後|接着|接著|并且|並且|再|and(?:\s+then)?|then)\s*)?|然后|然後|接着|接著|并且|並且|并|並|再)\s*|\s+(?:(?:and(?:\s+then)?|then)\s+)?|(?=[把将將]\s*(?:它的|其)?\s*(?:窗口|視窗|视窗))"#,
        options: .caseInsensitive
    )

    private nonisolated static let windowSelector = try! NSRegularExpression(
        pattern: #"(?:\s*[,，]\s*|\s+|(?=[(（]))(?<leftBracket>[(（])?\s*(?:窗口(?:编号|編號|号|號)|視窗編號|视窗编号|window\s+id)\s*[:：#]?\s*(?<id>\d{1,10})\s*(?<rightBracket>[)）])?$"#,
        options: .caseInsensitive
    )

    private nonisolated static let windowRequests: [(WindowVerb, NSRegularExpression)] = {
        let lead = #"^(?:(?:请|請|麻烦|麻煩|你|帮我|幫我|替我|现在|先)\s*)*"#
        let window = #"(?:窗口|視窗|视窗)"#
        let current = #"(?:(?:当前|當前|前台|前臺|这个|這個|这|這|它的|其|该|該)\s*)?"# + window
        let take = #"(?:把|将|將)\s*"#
        let end = #"(?:一下|一点|一點)?(?:吧|呀|啦)?$"#
        let name = #"(?<app>[\p{L}\p{N}\p{M} ._+·()（）“”「」『』《》-]{1,100}?)"#
        let named = name + #"\s*(?:的\s*)?"# + window
        let english = #"^(?:(?:please|can you|could you)\s+)?"#
        let dimensions = #"(?<arguments>\d{1,9}\s*(?:[×xX＊*]|乘以|乘|\bby\b)\s*\d{1,9})"#
        let coordinatePair = #"[+-−－＋]?\d{1,9}\s*[,，、]\s*[+-−－＋]?\d{1,9}"#
        let coordinates = #"(?<arguments>(?:"# + coordinatePair + #"|[（(]\s*"# + coordinatePair + #"\s*[）)]))"#
        let resizeTarget = #"\s*(?:到|为|為|成)?\s*"# + dimensions
        let moveTarget = #"\s*(?:到|至)\s*(?:(?:坐标|座標)\s*)?"# + coordinates
        func patterns(_ verb: WindowVerb, afterWindow: String, beforeWindow: String,
                      chineseArgument: String = "", englishVerb: String, englishArgument: String = "") -> [(WindowVerb, NSRegularExpression)] {
            let englishStart = english + englishVerb + #"\s+(?:the\s+)?"#
            let englishEnd = englishArgument + #"(?:\s+please)?$"#
            return [lead + "(?:" + take + ")?" + current + #"\s*"# + afterWindow + end,
                    lead + take + named + #"\s*"# + afterWindow + end,
                    lead + beforeWindow + #"\s*(?:"# + current + "|" + named + ")" + chineseArgument + end,
                    englishStart + #"(?:(?:current|frontmost|active|its|this|that)\s+)?window"# + englishEnd,
                    englishStart + name + #"(?:['’]s)?\s+window"# + englishEnd]
                .map { (verb, try! NSRegularExpression(pattern: $0, options: .caseInsensitive)) }
        }

        let maximize = #"(?:放大|最大化)"#
        let minimize = #"最小化"#
        let restore = #"(?:取消最小化|還原|还原|恢復|恢复)"#
        let resize = #"(?:調整|调整)"#
        let move = #"(?:移動|移动|移)"#
        return patterns(.maximize, afterWindow: maximize, beforeWindow: maximize, englishVerb: #"maximi[sz]e"#)
            + patterns(.minimize, afterWindow: minimize, beforeWindow: minimize, englishVerb: #"minimi[sz]e"#)
            + patterns(.restore, afterWindow: restore, beforeWindow: restore, englishVerb: #"(?:restore|unminimi[sz]e)"#)
            + patterns(.resize, afterWindow: #"(?:大小|尺寸)?\s*(?:調整|调整|調|调)"# + resizeTarget,
                       beforeWindow: resize, chineseArgument: #"\s*(?:大小|尺寸)?"# + resizeTarget,
                       englishVerb: #"resize"#, englishArgument: #"\s+to\s+"# + dimensions)
            + patterns(.move, afterWindow: move + moveTarget, beforeWindow: move, chineseArgument: moveTarget,
                       englishVerb: #"move"#, englishArgument: #"\s+to\s+"# + coordinates)
    }()

    nonisolated static func openRequestName(_ text: String) -> String? {
        guard windowRequest(text)?.openFirst != true else { return nil }
        return standaloneOpenRequestName(text)
    }

    // Strip speech punctuation and a device qualifier only at the boundary
    // of the command. Keep app punctuation (e.g. Music.app) and later steps.
    private nonisolated static func appCommand(_ text: String) -> String {
        let end = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "。！!？?."))
        let device = #"(?:on|in)\s+(?:(?:my|this|the)\s+)?(?:mac(?:book)?(?:\s+(?:air|pro))?|computer|desktop)"#
        return text.trimmingCharacters(in: end)
            .replacingOccurrences(of: #"(?i)^"# + device + #",?\s+"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)(?:,?\s+please|,?\s+for me)$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\s+"# + device + #"$"#, with: "", options: .regularExpression)
    }

    private nonisolated static func standaloneOpenRequestName(_ text: String) -> String? {
        let command = appCommand(text)
        guard !hasMultiStepOrNegation(command) else { return nil }
        for expression in openRequests {
            guard let result = expression.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
                  let name = Range(result.range(at: 1), in: command) else { continue }
            let rawSlice = String(command[name])
            // Do not hijack "打开...网页/链接/快捷方式" into plain app launch.
            if rawSlice.range(of: #"(?i)(?:网页|网站|链接|网址|官网|快捷方式|替身|设置|https?://|\b(?:web\s*(?:page|site)|browser|link|url|homepage|tab|in safari|in chrome|in firefox)\b)"#, options: .regularExpression) != nil {
                continue
            }
            let app = applicationName(rawSlice)
            if !app.isEmpty, !containsOpenContinuation(app) { return app }
        }
        return nil
    }

    private nonisolated static func containsOpenContinuation(_ app: String) -> Bool {
        // The fast path is only for a stand-alone launch. A following in-app action
        // can be spoken immediately after the app name, with no comma or conjunction.
        let afterName = #"(?<=[\p{L}\p{N}」』”\"）)])\s*"#
        let destination = #"(?:(?:去|到|在|进入|進入|切到)[^，。！？；,;!?\r\n]{0,48}?|里面|裡面|里边|裡邊|里|裡|内|內|并|並|然后|然後|再)"#
        let action = #"\s*(?:找|挑|选|選|查询|查詢|搜索|搜尋|看|点|點|播放|放|输入|輸入|滚动|捲動|打开|打開)\s*\S"#
        let english = #"\s+(?:and(?:\s+then)?|then|to)\s+(?:go|find|search|click|select|play|look|check|type|scroll|write|open|launch|read|press|tap|fill|send|submit|save|close|switch|copy|paste|drag|navigate)\b"#
        if app.range(of: afterName + destination + action + "|" + english,
                     options: [.regularExpression, .caseInsensitive]) != nil { return true }
        let normalized = app.folding(options: [.caseInsensitive, .widthInsensitive], locale: .current)
        return bundleAliases.keys.contains { name in
            guard normalized.hasPrefix(name) else { return false }
            return normalized.dropFirst(name.count).range(of: #"^\s*(?:点击|點擊|点开|點開|搜索|搜尋|查找|查詢|播放|滚动|捲動)\s*\S"#,
                                                          options: .regularExpression) != nil
        }
    }

    nonisolated static func quitRequestName(_ text: String) -> String? {
        let command = appCommand(text)
        guard !hasMultiStepOrNegation(command) else { return nil }
        // Questions about quitting are not quit commands.
        if command.range(of: #"(?:吗|么|呢|怎么|如何|为什么|能不能先别|了吗)$"#, options: .regularExpression) != nil {
            return nil
        }
        for expression in quitRequests {
            guard let result = expression.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)),
                  let name = Range(result.range(at: 1), in: command) else { continue }
            let rawSlice = String(command[name])
            if rawSlice.range(of: #"(?i)(?:网页|网站|标签页|页面|电脑|系统|屏幕|声音|静音|蓝牙|wifi|wi-fi|深色模式|夜间模式|闹钟|定时器|后台任务)"#,
                              options: .regularExpression) != nil {
                continue
            }
            let app = applicationName(rawSlice)
            if !app.isEmpty { return app }
        }
        return nil
    }

    private nonisolated static func hasMultiStepOrNegation(_ command: String) -> Bool {
        if command.range(of: #"[，,；;\r\n]|(?:然后|接着|再(?:去|帮|打|关|退|放|查|搜)|并且|顺便|同时|之后)"#,
                         options: .regularExpression) != nil {
            return true
        }
        if command.range(of: #"^(?:(?:请|請|麻烦|麻煩|你|先)\s*)*(?:不要|不用|别|別|不必|不能|don't\b|do\s+not\b|never\b)"#,
                         options: [.regularExpression, .caseInsensitive]) != nil {
            return true
        }
        return false
    }

    private nonisolated static let openRequests: [NSRegularExpression] = {
        let lead = #"^(?:(?:请|請|麻烦|麻煩|你|帮我|幫我|替我|现在|先|please\s+|(?:can|could|would|will)\s+you\s+)\s*)*"#
        let name = #"([^，,。；;\r\n！？!?]{1,180}?)"#
        return [#"(?:打开|打開|启动|啟動|(?:open|launch|start|bring up)\s+)\s*"# + name + #"(?:\s+please)?$"#,
                #"(?:把|将|將)\s*"# + name + #"\s*(?:打开|打開|启动|啟動)(?:一下|[吧呀啦])?$"#]
            .map { try! NSRegularExpression(pattern: lead + $0, options: .caseInsensitive) }
    }()

    private nonisolated static let quitRequests: [NSRegularExpression] = {
        let lead = #"^(?:(?:请|請|麻烦|麻煩|你|帮我|幫我|替我|现在|直接|please\s+|(?:can|could|would|will)\s+you\s+)\s*)*"#
        let name = #"([^，,。；;\r\n！？!?]{1,180}?)"#
        return [
            #"(?:关闭|關閉|退出|关掉|關掉|关了|關了|关一下|關一下|退掉|退了|停掉|结束|結束|quit\s+|close\s+|exit\s+|terminate\s+)\s*"# + name + #"(?:一下|[吧呀啦])?(?:\s+please)?$"#,
            #"(?:把|将|將)\s*"# + name + #"\s*(?:给\s*)?(?:关闭|關閉|退出|关掉|關掉|关了|關了|关一下|關一下|退掉|退了|停掉)(?:一下|[吧呀啦])?$"#
        ].map { try! NSRegularExpression(pattern: lead + $0, options: .caseInsensitive) }
    }()

    nonisolated static func applicationName(_ raw: String) -> String {
        let quotes = CharacterSet(charactersIn: "\"“”‘’「」『』《》")
        return raw.trimmingCharacters(in: .whitespacesAndNewlines.union(quotes))
            .replacingOccurrences(of: #"^(?:(?:(?:mac(?![a-z])|电脑|電腦|后台|後台)\s*上?|桌面(?:上|端|版)?)(?:的)?\s*|(?:the\s+)?(?:native|installed|desktop)\s+|the\s+)"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"(?:\s*(?:这个|這個)?\s*(?:客户端|客戶端|桌面端|桌面版|软件|軟體|程序|应用|應用|窗口|視窗)|\s+(?:desktop\s+)?(?:app|application|window|client))$"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines.union(quotes))
    }

    func resolveURL(named name: String) throws -> (url: URL, name: String, bundleID: String) {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = Self.applicationName(query)
        let resolved: Identity
        if normalized == query || normalized.isEmpty {
            resolved = try resolve(query, exact: false, preferRunning: false)
        } else if let unchanged = try? resolve(query, exact: true, preferRunning: false) {
            resolved = unchanged
        } else {
            resolved = try resolve(normalized, exact: false, preferRunning: false)
        }
        return (resolved.url, resolved.name, resolved.bundleID)
    }

    func plan(action: String, name: String = "", destination: String? = nil, exactName: Bool = false,
              windowOperation: WindowOperation? = nil, windowID: Int? = nil) throws -> Plan {
        guard let parsedAction = Action(rawValue: action) else {
            throw Failure(message: "应用操作需要是 open、activate、quit、hide、reveal、create_shortcut 或 list_running。")
        }
        if parsedAction == .listRunning {
            return Plan(action: .listRunning, app: nil, process: nil, destination: nil)
        }
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, query.utf8.count <= 256, !query.contains("\0"),
              query.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else {
            throw Failure(message: "请提供应用名称或 Bundle ID。")
        }

        let preferRunning = [.quit, .activate, .hide].contains(parsedAction)
        let app: Identity
        if query.hasPrefix("/"), query.lowercased().hasSuffix(".app") {
            guard let direct = identity(URL(fileURLWithPath: query)) else {
                throw Failure(message: "指定的 .app 路径不是有效的 macOS 应用程序。")
            }
            app = direct
        } else {
            let normalized = Self.applicationName(query)
            if normalized == query || normalized.isEmpty {
                app = try resolve(query, exact: exactName || parsedAction == .quit, preferRunning: preferRunning)
            } else if let unchanged = try? resolve(query, exact: true, preferRunning: preferRunning) {
                app = unchanged
            } else {
                app = try resolve(normalized, exact: exactName || parsedAction == .quit, preferRunning: preferRunning)
            }
        }

        if app.bundleID == Bundle.main.bundleIdentifier {
            if windowOperation != nil { throw Failure(message: "请选择要操作的外部应用窗口。") }
            if [.quit, .hide].contains(parsedAction) {
                throw Failure(message: "请直接使用 Plaude 面板或菜单栏退出 Plaude。")
            }
        }

        let process: ProcessIdentity?
        switch parsedAction {
        case .open, .reveal, .createShortcut, .listRunning:
            process = nil
        case .quit:
            if Self.protectedSystemBundles.contains(folded(app.bundleID)) || app.url.path.hasPrefix("/System/Library/CoreServices/") {
                throw Failure(message: "「\(app.name)」是 macOS 核心系统服务，不能直接退出。")
            }
            let instances = quitInstances(app)
            if let primary = selectPrimaryInstance(instances) {
                process = ProcessIdentity(pid: primary.processIdentifier, launchDate: primary.launchDate)
            } else {
                process = nil
            }
        case .activate, .hide:
            let instances = quitInstances(app)
            guard let primary = selectPrimaryInstance(instances) else {
                throw Failure(message: "「\(app.name)」当前未运行。")
            }
            process = ProcessIdentity(pid: primary.processIdentifier, launchDate: primary.launchDate)
        }
        return Plan(action: parsedAction, app: app, process: process, destination: destination,
                    windowOperation: windowOperation, windowID: windowID)
    }

    func runningApplication(named name: String) throws -> NSRunningApplication {
        try running(plan(action: "activate", name: name))
    }

    static func target(for app: NSRunningApplication) -> Target? {
        guard !app.isTerminated, let id = app.bundleIdentifier, let url = app.bundleURL,
              let bundle = Bundle(url: url), bundle.bundleIdentifier == id else { return nil }
        return Target(
            name: app.localizedName ?? url.deletingPathExtension().lastPathComponent,
            bundleID: id,
            category: bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String
        )
    }

    /// AppKit activation can be declined for an accessory process. Request
    /// AX focus on the same process only while the original foreground and
    /// the native turn are unchanged. Never click to obtain focus.
    static func activate(_ app: NSRunningApplication, validate: () throws -> Void) async throws {
        let workspace = NSWorkspace.shared
        let original = workspace.frontmostApplication?.processIdentifier
        let pid = app.processIdentifier
        guard original != pid, !app.isTerminated else { return }
        try validate()
        if NSApp?.isActive == true { NSApp?.yieldActivation(to: app) }
        let accepted = app.activate()
        let start = ContinuousClock.now
        let deadline = start + .milliseconds(700)
        var pendingAX = true
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let front = workspace.frontmostApplication?.processIdentifier
            if front == pid || app.isTerminated { return }
            if let front, front != original { return }
            if pendingAX, !accepted || ContinuousClock.now >= start + .milliseconds(100) {
                pendingAX = false
                try validate()
                let element = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(element, 0.2)
                AXUIElementSetAttributeValue(element, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
            try await Task.sleep(for: .milliseconds(15))
        }
    }

    func perform(_ plan: Plan, valid: @escaping () -> Bool) async throws -> Receipt {
        try check(valid)
        if plan.action == .listRunning {
            let apps = workspace.runningApplications
                .filter { !$0.isTerminated && $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
                .compactMap { app -> String? in
                    let name = app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
                    guard !name.isEmpty else { return nil }
                    let activeTag = app.isActive ? "（前台）" : ""
                    return "• \(name)\(activeTag) — \(app.bundleIdentifier ?? "")"
                }
            let summary = apps.isEmpty ? "当前没有打开的前台桌面应用。" : "当前正在运行的应用（共 \(apps.count) 个）：\n" + apps.joined(separator: "\n")
            return Receipt(text: summary, application: nil, target: plan.target, confirmed: true)
        }

        guard let plannedApp = plan.app else {
            throw Failure(message: "未找到目标应用。")
        }

        let current = identity(plannedApp.url) ?? plannedApp
        let title = "「\(plannedApp.name)」"
        let target = current.target

        switch plan.action {
        case .open:
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.createsNewApplicationInstance = false
            try check(valid)
            let opened = try await workspace.openApplication(at: plannedApp.url, configuration: configuration)
            try check(valid)
            guard !opened.isTerminated,
                  opened.bundleIdentifier == nil || folded(opened.bundleIdentifier ?? "") == folded(plannedApp.bundleID) else {
                throw Failure(message: "macOS 返回的应用与请求目标不一致。")
            }
            return Receipt(text: "已打开\(title)。", application: opened, target: target, confirmed: true)

        case .activate:
            let app = try running(plan)
            try check(valid)
            if plan.windowOperation != nil {
                return Receipt(text: "", application: app, target: target, confirmed: true)
            }
            try await Self.activate(app) { try self.check(valid) }
            try check(valid)
            if app.isActive, workspace.frontmostApplication?.processIdentifier == app.processIdentifier {
                return Receipt(text: "已将\(title)切到前台。", application: app, target: target, confirmed: true)
            }
            return Receipt(text: "已请求将\(title)切到前台。", application: app, target: target, confirmed: false)

        case .hide:
            let app = try running(plan)
            try check(valid)
            _ = app.hide()
            return Receipt(text: "已隐藏\(title)窗口。", application: app, target: target, confirmed: true)

        case .reveal:
            workspace.activateFileViewerSelecting([plannedApp.url])
            return Receipt(text: "已在 Finder 中显示\(title)：\(plannedApp.url.path)",
                           application: nil, target: target, confirmed: true, fileURL: plannedApp.url)

        case .createShortcut:
            let aliasURL = try PiriFiles.writeShortcutFile(
                for: plannedApp.url,
                preferredName: plannedApp.name,
                destinationPath: plan.destination
            )
            return Receipt(
                text: "已为\(title)创建快捷方式：\(aliasURL.path)",
                application: nil,
                target: target,
                confirmed: true,
                fileURL: aliasURL
            )

        case .quit:
            return try await quit(plan, appIdentity: plannedApp, target: target, valid: valid)

        case .listRunning:
            throw Failure(message: "无效的应用列表分支。")
        }
    }

    private func quit(_ plan: Plan, appIdentity: Identity, target: Target, valid: () -> Bool) async throws -> Receipt {
        let title = "「\(target.name)」"
        let initial = quitInstances(appIdentity)
        guard !initial.isEmpty else {
            return Receipt(text: "\(title)当前未运行，无需关闭。", application: nil, target: target, confirmed: true, quitState: .alreadyExited)
        }

        // Terminate every eligible main/accessory process belonging to this bundle ID (handling
        // relocated `.app.original` launchers and companion menu-bar controllers cleanly).
        var sentTerminate = false
        for instance in initial {
            if let expected = plan.process, initial.count == 1,
               instance.processIdentifier != expected.pid {
                continue
            }
            if instance.terminate() { sentTerminate = true }
        }

        let fastDeadline = ContinuousClock.now + .milliseconds(850)
        while hasLiveBundle(target.bundleID), ContinuousClock.now < fastDeadline {
            try await Task.sleep(for: .milliseconds(30))
            try check(valid)
        }

        // Some apps (e.g. tray/menu-bar mode players) ignore initial NSRunningApplication.terminate()
        // until they receive a direct kAEQuitApplication AppleEvent targeted at their PID.
        if hasLiveBundle(target.bundleID) {
            for instance in quitInstances(appIdentity) {
                if Self.sendQuitAppleEvent(pid: instance.processIdentifier) {
                    sentTerminate = true
                }
                _ = instance.terminate()
            }
            let finalDeadline = ContinuousClock.now + .milliseconds(1700)
            while hasLiveBundle(target.bundleID), ContinuousClock.now < finalDeadline {
                try await Task.sleep(for: .milliseconds(35))
                try check(valid)
            }
        }

        try check(valid)
        if !hasLiveBundle(target.bundleID) {
            return Receipt(text: "已关闭\(title)。", application: nil, target: target, confirmed: true, quitState: .terminated)
        }
        if !sentTerminate {
            throw Failure(message: "macOS 未接受关闭\(title)的请求。")
        }
        return Receipt(
            text: "已向\(title)发送退出请求，应用正在关闭或等待未保存内容确认。",
            application: nil, target: target, confirmed: false, quitState: .pending
        )
    }

    private static func sendQuitAppleEvent(pid: pid_t) -> Bool {
        var targetPID = pid
        let address = NSAppleEventDescriptor(
            descriptorType: typeKernelProcessID,
            bytes: &targetPID,
            length: MemoryLayout<pid_t>.size
        )
        let event = NSAppleEventDescriptor.appleEvent(
            withEventClass: AEEventClass(kCoreEventClass),
            eventID: AEEventID(kAEQuitApplication),
            targetDescriptor: address,
            returnID: AEReturnID(kAutoGenerateReturnID),
            transactionID: AETransactionID(kAnyTransactionID)
        )
        guard let aePtr = event.aeDesc else { return false }
        var reply = AEDesc()
        let status = AESendMessage(aePtr, &reply, AESendMode(kAENoReply), kAEDefaultTimeout)
        AEDisposeDesc(&reply)
        return status == noErr
    }

    private func hasLiveBundle(_ id: String) -> Bool {
        let targetID = folded(id)
        return workspace.runningApplications.contains {
            !$0.isTerminated && $0.activationPolicy != .prohibited && folded($0.bundleIdentifier ?? "") == targetID
        }
    }

    private func quitInstances(_ app: Identity) -> [NSRunningApplication] {
        let targetID = folded(app.bundleID)
        let myPID = ProcessInfo.processInfo.processIdentifier
        return workspace.runningApplications.filter { running in
            guard !running.isTerminated,
                  running.processIdentifier != myPID,
                  running.activationPolicy != .prohibited else { return false }
            if let bid = running.bundleIdentifier, !bid.isEmpty, folded(bid) == targetID {
                return true
            }
            return running.bundleURL.map(canonical) == app.url
        }
    }

    private func selectPrimaryInstance(_ instances: [NSRunningApplication]) -> NSRunningApplication? {
        instances.first(where: { $0.activationPolicy == .regular }) ?? instances.first
    }

    private func resolve(_ query: String, exact: Bool = false, preferRunning: Bool = false) throws -> Identity {
        let key = folded(query)
        let providerBundles = PiriMusicRouting.player(forBundleID: query) == nil
            ? (PiriMusicRouting.player(forAppName: query)?.bundleIDs ?? []) : [query]
        let aliasBundle = Self.bundleAliases[key]
        let candidateBundleIDs = ([aliasBundle].compactMap { $0 } + providerBundles).map(folded)

        let running = workspace.runningApplications.filter { !$0.isTerminated && $0.activationPolicy != .prohibited }

        // 1. Running-first resolution (like Claudex NativeDesktopHelper.quit): ensures relocated
        //    bundles (e.g. `.app.original` on external volumes) or active processes always match cleanly.
        if preferRunning {
            if !candidateBundleIDs.isEmpty {
                let liveMatches = running.filter { app in
                    guard let bid = app.bundleIdentifier else { return false }
                    return candidateBundleIDs.contains(folded(bid))
                }
                if let primary = selectPrimaryInstance(liveMatches), let liveIdentity = identity(forRunning: primary) {
                    return liveIdentity
                }
            }
            let byRunningName = running.filter { app in
                let directNames = [
                    app.localizedName,
                    app.bundleIdentifier,
                    app.executableURL?.lastPathComponent,
                    app.bundleURL?.lastPathComponent,
                    app.bundleURL?.deletingPathExtension().lastPathComponent
                ].compactMap { $0 }.map(folded)
                if directNames.contains(key) { return true }
                if let url = app.bundleURL, aliases(canonical(url), runningNames: [app.localizedName].compactMap { $0 }).contains(key) {
                    return true
                }
                return false
            }
            let uniqueBundles = Dictionary(grouping: byRunningName, by: { folded($0.bundleIdentifier ?? $0.bundleURL?.path ?? "") })
            if uniqueBundles.count == 1, let group = uniqueBundles.values.first,
               let primary = selectPrimaryInstance(group), let liveIdentity = identity(forRunning: primary) {
                return liveIdentity
            }
        }

        // 2. Direct LaunchServices lookup by Bundle ID.
        let bundleQuery = aliasBundle ?? providerBundles.first ?? query
        if let url = workspace.urlForApplication(withBundleIdentifier: bundleQuery),
           let app = identity(url), folded(app.bundleID) == folded(bundleQuery) {
            return app
        }

        // 3. Full scan across running apps + installed application roots (including external volumes).
        let runningURLs = running.compactMap(\.bundleURL).map(canonical)
        let roots = Self.applicationRoots(files: files)
        let installed = roots.flatMap {
            (try? files.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? []
        }.filter { $0.pathExtension.lowercased() == "app" && !$0.lastPathComponent.hasPrefix(".") }.map(canonical)
        let candidates = Set(runningURLs + installed)
        let applications = candidates.compactMap(identity)

        if !candidateBundleIDs.isEmpty {
            let verified = applications.filter { candidateBundleIDs.contains(folded($0.bundleID)) }
            if let preferred = verified.first(where: { !$0.url.path.contains(".original") }) ?? verified.first {
                return preferred
            }
            throw Failure(message: "没有找到名为「\(query)」的 macOS 应用。")
        }

        let runningNames = Dictionary(grouping: running, by: { $0.bundleURL.map(canonical) })
        let index = applications.map { app in
            let names = runningNames[app.url]?.compactMap(\.localizedName) ?? []
            return (app, aliases(app.url, runningNames: names))
        }
        let exactMatches = deduplicateByBundleID(index.filter { $0.1.contains(key) }.map(\.0))
        let matches = (!exact && exactMatches.isEmpty && key.count >= 2
            ? deduplicateByBundleID(index.filter { $0.1.contains(where: { $0.contains(key) }) }.map(\.0))
            : exactMatches).sorted { $0.name < $1.name }

        if matches.count == 1, let app = matches.first { return app }
        if matches.isEmpty { throw Failure(message: "没有找到名为「\(query)」的 macOS 应用。") }
        let choices = matches.prefix(4).map { "\($0.name)（\($0.bundleID)）" }.joined(separator: "、")
        throw Failure(message: "应用名称有多个匹配项：\(choices)。请指定更完整的名称或 Bundle ID。")
    }

    private func deduplicateByBundleID(_ list: [Identity]) -> [Identity] {
        var byID: [String: Identity] = [:]
        for item in list {
            let key = folded(item.bundleID)
            if let existing = byID[key] {
                if existing.url.path.contains(".original") && !item.url.path.contains(".original") {
                    byID[key] = item
                }
            } else {
                byID[key] = item
            }
        }
        return Array(byID.values)
    }

    nonisolated static func applicationRoots(files: FileManager = .default) -> [URL] {
        let paths = [
            "/Applications", "/Applications/Utilities", "/System/Applications",
            "/System/Applications/Utilities", "/System/Library/CoreServices"
        ].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let user = files.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        let volumes = files.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeIsLocalKey], options: .skipHiddenVolumes) ?? []
        let external = volumes.filter {
            $0.path != "/" && (try? $0.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        }.map { $0.appendingPathComponent("Applications", isDirectory: true) }
        return paths + [user] + external
    }

    private func identity(forRunning running: NSRunningApplication) -> Identity? {
        if let url = running.bundleURL, let resolved = identity(url) {
            return resolved
        }
        guard let id = running.bundleIdentifier, !id.isEmpty, let url = running.bundleURL else { return nil }
        let name = running.localizedName ?? url.deletingPathExtension().lastPathComponent
        return Identity(url: canonical(url), target: Target(name: name, bundleID: id, category: nil), fileID: nil)
    }

    private func identity(_ location: URL) -> Identity? {
        let url = canonical(location)
        let ext = url.pathExtension.lowercased()
        guard (ext == "app" || url.lastPathComponent.lowercased().hasSuffix(".app.original")),
              !url.path.contains(".app/Contents/"),
              let bundle = Bundle(url: url), let id = bundle.bundleIdentifier, !id.isEmpty,
              let executable = bundle.executableURL, files.isExecutableFile(atPath: executable.path) else { return nil }
        let name = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String
            ?? bundle.localizedInfoDictionary?["CFBundleName"] as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        let fileID = (try? url.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier) as? NSObject
        let target = Target(name: name, bundleID: id, category: bundle.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String)
        return Identity(url: url, target: target, fileID: fileID)
    }

    private func aliases(_ url: URL, runningNames: [String]) -> Set<String> {
        let keys = ["CFBundleDisplayName", "CFBundleName"]
        let bundle = Bundle(url: url)
        let finderName = files.displayName(atPath: url.path)
        let fileNames = [url.lastPathComponent, url.deletingPathExtension().lastPathComponent,
                         finderName, (finderName as NSString).deletingPathExtension]
        let nameKeys = keys + ["CFBundleExecutable", "CFBundleIdentifier"]
        let base = nameKeys.compactMap { bundle?.infoDictionary?[$0] as? String }
        let localized = keys.compactMap { bundle?.localizedInfoDictionary?[$0] as? String }
        var names = Set((fileNames + runningNames + base + localized).map(folded))
        for language in bundle?.localizations ?? [] {
            guard let stringsURL = bundle?.url(forResource: "InfoPlist", withExtension: "strings", subdirectory: nil, localization: language),
                  let data = try? Data(contentsOf: stringsURL), data.count <= 256 * 1024,
                  let dictionary = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] else { continue }
            names.formUnion(keys.compactMap { dictionary[$0] as? String }.map(folded))
        }
        return names
    }

    private func running(_ plan: Plan) throws -> NSRunningApplication {
        if let target = plan.process, target.pid != ProcessInfo.processInfo.processIdentifier,
           let app = NSRunningApplication(processIdentifier: target.pid), !app.isTerminated {
            if let planned = plan.app, let bid = app.bundleIdentifier, folded(bid) == folded(planned.bundleID) {
                return app
            }
        }
        if let planned = plan.app, let live = selectPrimaryInstance(quitInstances(planned)) {
            return live
        }
        throw Failure(message: "应用进程已结束或未运行，请重新指定应用。")
    }

    private func check(_ valid: () -> Bool) throws {
        try Task.checkCancellation()
        guard valid() else { throw Failure(message: "此次应用操作已过期。") }
    }

    private func canonical(_ url: URL) -> URL { url.standardizedFileURL.resolvingSymlinksInPath() }

    private func folded(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static let protectedSystemBundles: Set<String> = [
        "com.apple.finder", "com.apple.loginwindow", "com.apple.dock", "com.apple.systemuiserver", "com.apple.windowserver"
    ]

    private nonisolated static let bundleAliases = [
        "网易云": "com.netease.163music", "网易云音乐": "com.netease.163music", "网易音乐": "com.netease.163music",
        "網易雲": "com.netease.163music", "網易雲音樂": "com.netease.163music",
        "netease music": "com.netease.163music", "neteasemusic": "com.netease.163music",
        "netease cloud music": "com.netease.163music", "neteasecloudmusic": "com.netease.163music",
        "b站": "com.bilibili.bilibiliPC", "b 站": "com.bilibili.bilibiliPC",
        "哔哩哔哩": "com.bilibili.bilibiliPC", "嗶哩嗶哩": "com.bilibili.bilibiliPC",
        "哔哩哔哩客户端": "com.bilibili.bilibiliPC", "bilibili": "com.bilibili.bilibiliPC",
        "微信": "com.tencent.xinWeChat", "wechat": "com.tencent.xinWeChat",
        "qq": "com.tencent.qq", "抖音": "com.bytedance.douyin.desktop", "douyin": "com.bytedance.douyin.desktop",
        "ego": "com.citrolabs.ego.lite", "ego lite": "com.citrolabs.ego.lite", "ego浏览器": "com.citrolabs.ego.lite",
        "qq音乐": "com.tencent.QQMusicMac", "qq 音乐": "com.tencent.QQMusicMac",
        "绿联云": "com.ugreen.nas", "绿联": "com.ugreen.nas", "ugreen nas": "com.ugreen.nas",
        "系统设置": "com.apple.systempreferences", "设置": "com.apple.systempreferences",
        "访达": "com.apple.finder", "finder": "com.apple.finder",
        "终端": "com.apple.Terminal", "terminal": "com.apple.Terminal"
    ]
}

import AppKit
import ApplicationServices
import Foundation

/// Operates Clock's own alarms and timers through its accessibility controls.
@MainActor
final class PiriSystemTimers {
    static let shared = PiriSystemTimers()
    static let clockBundleID = "com.apple.clock"

    private var inFlight = false

    func handle(_ args: [String: Any], valid: @escaping () -> Bool) async -> PiToolResult {
        do {
            guard valid(), !Task.isCancelled else { throw CancellationError() }
            guard !inFlight else { throw Failure("时钟正在执行另一项操作。") }
            let request = try Request(args)
            guard AXIsProcessTrusted() else {
                throw Failure("请在「系统设置 → 隐私与安全性 → 辅助功能」允许 Plaude 操作 macOS 时钟。")
            }
            inFlight = true
            defer { inFlight = false }
            let access = try await ClockAccess.open(valid: valid)
            let window = try await access.select(request.kind)
            switch request {
            case .startTimer(let seconds, let title):
                let entry = try await access.startTimer(seconds: seconds, title: title, in: window)
                return Self.receipt(.timer, status: "已启动", entries: [entry],
                                    text: "已在 macOS 时钟启动「\(title)」 · \(Self.duration(seconds))。")
            case .startAlarm(let alarm):
                let entry = try await access.startAlarm(alarm, in: window)
                return Self.receipt(.alarm, status: "已设置", entries: [entry],
                                    text: "已在 macOS 时钟设置「\(alarm.title)」 · \(alarm.summary)。")
            case .list(let kind):
                let entries = try await access.awaitEntries(kind, in: window)
                return Self.receipt(kind, status: nil, entries: entries,
                                    text: entries.isEmpty ? "macOS 时钟里没有\(kind.title)。"
                                        : entries.map(\.summary).joined(separator: "\n"))
            case .cancel(let kind, let id, let title):
                let entry = try await access.cancel(kind, id: id, title: title, in: window)
                return Self.receipt(kind, status: "已取消", entries: [entry],
                                    text: "已在 macOS 时钟取消「\(entry.title)」。")
            }
        } catch is CancellationError {
            return .init(text: "时钟操作已取消。", ok: false)
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    private static func receipt(_ kind: Kind, status: String?, entries: [Entry], text: String) -> PiToolResult {
        let items = entries.prefix(4).map { PiriReplyCard.Schedule.Item(title: $0.title, subtitle: $0.detail) }
        return .init(text: text, replyCard: .schedule(.init(kind: kind.cardKind, status: status,
                                                            items: items, hasMore: entries.count > items.count)))
    }

    private static func duration(_ seconds: Int) -> String {
        [seconds / 3600, seconds / 60 % 60, seconds % 60].enumerated().compactMap { index, value in
            value > 0 ? "\(value)" + [" 小时", " 分", " 秒"][index] : nil
        }.joined(separator: " ")
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    private enum Kind: String {
        case timer, alarm

        var segment: Int { self == .alarm ? 1 : 3 }
        var cardKind: PiriReplyCard.Schedule.Kind { self == .alarm ? .alarm : .timer }
        var title: String { cardKind.title }
    }

    private struct Entry {
        let id: String
        let title: String
        let detail: String
        let row: AXUIElement
        var enabled: Bool = true

        var summary: String { "「\(title)」\(detail) · 编号 \(id)" }
    }

    private enum Request {
        case startTimer(Int, String)
        case startAlarm(Alarm)
        case list(Kind)
        case cancel(Kind, id: String?, title: String?)

        var kind: Kind {
            switch self {
            case .startTimer: .timer
            case .startAlarm: .alarm
            case .list(let kind), .cancel(let kind, _, _): kind
            }
        }

        init(_ args: [String: Any]) throws {
            let specifiedKind = Self.value("kind", args).flatMap(Kind.init(rawValue:))
            if args["kind"] != nil && specifiedKind == nil { throw Failure("请选择计时器或闹钟。") }
            switch Self.value("action", args) {
            case "list":
                self = .list(specifiedKind ?? .timer)
            case "cancel":
                let id = Self.value("id", args)
                let title = Self.value("title", args)
                guard id != nil || title != nil else { throw Failure("请指定时钟项目的完整名称或编号。") }
                self = .cancel(specifiedKind ?? .timer, id: id, title: title)
            case "start":
                if args["at"] != nil, args["seconds"] == nil, specifiedKind != .timer {
                    self = .startAlarm(try Alarm(args))
                } else if args["at"] == nil, args["seconds"] != nil, specifiedKind != .alarm {
                    guard args["repeat"] == nil, args["timezone"] == nil,
                          let numeric = args["seconds"] as? NSNumber,
                          CFGetTypeID(numeric) != CFBooleanGetTypeID() else {
                        throw Failure("计时器需要单次倒计时，时长精确到秒。")
                    }
                    let seconds = numeric.doubleValue
                    guard seconds.isFinite, seconds.rounded() == seconds, (1...86_399).contains(seconds) else {
                        throw Failure("时钟计时器的时长必须在 1 秒到 23 小时 59 分 59 秒之间。")
                    }
                    self = .startTimer(Int(seconds), Self.value("title", args) ?? Kind.timer.title)
                } else {
                    throw Failure("计时器需要时长，闹钟需要一个具体时间。")
                }
            default:
                throw Failure("请选择设置、查看或取消时钟项目。")
            }
        }

        static func value(_ key: String, _ args: [String: Any]) -> String? {
            let value = (args[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
    }

    private struct Alarm {
        enum Cycle: String {
            case daily, weekly
        }

        let title: String
        let date: Date
        let cycle: Cycle?
        let hour: Int
        let minute: Int
        let weekday: Int

        init(_ args: [String: Any]) throws {
            title = Request.value("title", args) ?? Kind.alarm.title
            let parser = ISO8601DateFormatter()
            guard let raw = Request.value("at", args), let parsed = parser.date(from: raw) else {
                throw Failure("闹钟需要含时区的时间，例如 2026-12-06T08:00:00+08:00。")
            }
            if let repeatRule = args["repeat"] {
                guard let value = repeatRule as? String, let rule = Cycle(rawValue: value) else {
                    throw Failure("时钟闹钟的重复规则可指定每天或每周。")
                }
                cycle = rule
            } else {
                cycle = nil
            }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            if let timeZone = args["timezone"] {
                guard let name = timeZone as? String, let zone = TimeZone(identifier: name),
                      zone == calendar.timeZone else {
                    throw Failure("时钟闹钟跟随本机时区。请用本机时间设置重复闹钟。")
                }
            }
            let components = calendar.dateComponents([.hour, .minute, .second, .weekday], from: parsed)
            guard let hour = components.hour, let minute = components.minute, let weekday = components.weekday,
                  components.second == 0 else {
                throw Failure("macOS 时钟的闹钟精确到分钟。")
            }
            date = parsed
            self.hour = hour
            self.minute = minute
            self.weekday = weekday
            try verifyNext()
        }

        func verifyNext(now: Date = .now) throws {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .current
            var match = DateComponents(hour: hour, minute: minute, second: 0)
            if cycle == .weekly { match.weekday = weekday }
            guard let next = calendar.nextDate(after: now, matching: match, matchingPolicy: .strict),
                  next == date else {
                throw Failure("时钟闹钟会在所设时间的下一次出现时响铃。指定其他日期请用提醒事项。")
            }
        }

        var description: String { date.formatted(.dateTime.hour().minute()) }

        var summary: String {
            switch cycle {
            case .daily: "每天 \(description)"
            case .weekly: date.formatted(.dateTime.weekday(.wide).hour().minute())
            case nil: date.formatted(.dateTime.month().day().hour().minute())
            }
        }
    }

    @MainActor
    private struct ClockAccess {
        let root: AXUIElement
        let valid: () -> Bool

        static func open(valid: @escaping () -> Bool) async throws -> Self {
            let workspace = NSWorkspace.shared
            func appRoot(_ app: NSRunningApplication) throws -> AXUIElement {
                guard app.bundleIdentifier == PiriSystemTimers.clockBundleID, !app.isTerminated else {
                    throw Failure("无法确认 macOS 时钟进程。")
                }
                let root = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(root, 0.3)
                return root
            }
            if let running = NSRunningApplication.runningApplications(withBundleIdentifier: PiriSystemTimers.clockBundleID)
                .first(where: { !$0.isTerminated }) {
                let access = Self(root: try appRoot(running), valid: valid)
                if !access.children(access.root, "AXWindows").isEmpty { return access }
            }
            guard let url = workspace.urlForApplication(withBundleIdentifier: PiriSystemTimers.clockBundleID) else {
                throw Failure("找不到 macOS 时钟。")
            }
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            let app = try await workspace.openApplication(at: url, configuration: config)
            let root = try appRoot(app)
            return Self(root: root, valid: valid)
        }

        func select(_ kind: Kind) async throws -> AXUIElement {
            let window = try await wait("无法找到 macOS 时钟窗口。") {
                unique(children(root, "AXWindows").filter { string($0, "AXIdentifier") == "SceneWindow" })
            }
            guard !nodes(window).contains(where: { string($0, "AXRole") == "AXSheet" }) else {
                throw Failure("时钟里有一个打开的编辑窗口，请先完成或关闭。")
            }
            guard let tab = segment(kind, in: window) else { throw Failure("无法识别时钟的\(kind.title)标签页。") }
            if !selected(tab) {
                try action(tab)
                _ = try await wait("无法切到时钟的\(kind.title)标签页。") {
                    segment(kind, in: window).flatMap { selected($0) ? $0 : nil }
                }
            }
            return window
        }

        func awaitEntries(_ kind: Kind, in window: AXUIElement) async throws -> [Entry] {
            try await wait("无法读取 macOS 时钟的\(kind.title)列表。") { visibleEntries(kind, in: window) }
        }

        private func visibleEntries(_ kind: Kind, in window: AXUIElement) -> [Entry]? {
            guard children(root, "AXWindows").contains(where: { CFEqual($0, window) }),
                  let tab = segment(kind, in: window), selected(tab),
                  !nodes(window).contains(where: { string($0, "AXRole") == "AXSheet" }) else { return nil }
            let found = entries(kind, in: window)
            if !found.isEmpty { return found }
            switch kind {
            case .timer:
                return item("TimePicker", in: window) != nil ? [] : nil
            case .alarm:
                let emptyTitles = [clockText("NO_ALARMS"), "未设置闹钟", "No Alarms"]
                let empty = nodes(window).contains {
                    string($0, "AXRole") == "AXStaticText" && emptyTitles.contains(string($0, "AXDescription"))
                }
                return empty ? [] : nil
            }
        }

        func entries(_ kind: Kind, in window: AXUIElement) -> [Entry] {
            nodes(window).compactMap { row in
                let id = string(row, "AXIdentifier")
                switch kind {
                case .timer:
                    guard string(row, "AXRole") == "AXGroup", UUID(uuidString: id) != nil,
                          let label = children(row).first(where: { string($0, "AXRole") == "AXStaticText"
                              && string($0, "AXIdentifier") == id }) else { return nil }
                    let description = string(label, "AXDescription")
                    let parts = description.split(separator: ",", maxSplits: 1).map {
                        $0.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                    guard let remaining = parts.first else { return nil }
                    return .init(id: id, title: parts.count == 2 ? parts[1] : kind.title,
                                 detail: remaining, row: row)
                case .alarm:
                    guard string(row, "AXRole") == "AXButton", id.hasPrefix("Alarm-"),
                          let toggle = item("AlarmEnableSwitch", in: row),
                          let label = item("AlarmNameLabel", in: row) else { return nil }
                    let enabled = selected(toggle)
                    let time = children(row).first { string($0, "AXRole") == "AXStaticText"
                        && string($0, "AXIdentifier").isEmpty }.map { string($0, "AXDescription") }
                    let repeatRule = item("AlarmScheduleLabel", in: row).map { string($0, "AXDescription") }
                    let detail = [time, repeatRule, enabled ? "已开启" : "已关闭"].compactMap { $0 }.joined(separator: " · ")
                    return .init(id: id, title: string(label, "AXDescription"), detail: detail,
                                 row: row, enabled: enabled)
                }
            }
        }

        func startTimer(seconds: Int, title: String, in window: AXUIElement) async throws -> Entry {
            let existing = Set(try await awaitEntries(.timer, in: window).map(\.id))
            let opensSheet = item("TimePicker", in: window) == nil
            if opensSheet {
                try action(toolbarAdd(in: window))
                let custom = try await wait("时钟没有显示自定义计时器选项。") { item("showAddView", in: window) }
                try action(custom)
            }
            let scope = opensSheet ? try await wait("时钟没有打开计时器编辑窗口。", {
                unique(nodes(window).filter { string($0, "AXRole") == "AXSheet" })
            }) : window
            var committed = false
            defer {
                if opensSheet && !committed { dismissTimerSheet(scope) }
            }
            let picker = try await wait("时钟没有显示计时器设置。") { item("TimePicker", in: scope) }
            if opensSheet { try await Task.sleep(for: .milliseconds(260)) }
            try await setTimerDuration(seconds, picker: picker)
            guard let parent = element("AXParent", in: picker),
                  let field = unique(children(parent).filter { string($0, "AXRole") == "AXTextField" }),
                  let start = opensSheet ? timerSheetActions(scope)?.start : item("PauseResumeButton", in: parent),
                  durationValues(in: picker) == [seconds / 3600, seconds / 60 % 60, seconds % 60] else {
                throw Failure("无法核对时钟的计时器设置。")
            }
            try setValue(title as CFString, on: field)
            guard string(field, "AXValue") == title else { throw Failure("时钟没有保留计时器名称。") }
            try action(start)
            committed = true
            let entry = try await wait("时钟收到了启动操作，但暂时无法确认计时器。请先在时钟里查看。", afterCommit: true) {
                unique(entries(.timer, in: window).filter { !existing.contains($0.id) && $0.title == title })
            }
            return Entry(id: entry.id, title: title, detail: PiriSystemTimers.duration(seconds), row: entry.row)
        }

        func startAlarm(_ alarm: Alarm, in window: AXUIElement) async throws -> Entry {
            let existing = try await awaitEntries(.alarm, in: window)
            try action(toolbarAdd(in: window))
            let sheet = try await wait("时钟没有打开闹钟编辑窗口。") {
                unique(nodes(window).filter { string($0, "AXRole") == "AXSheet" })
            }
            var saved = false
            defer {
                if !saved, let cancel = element("AXCancelButton", in: sheet) {
                    AXUIElementPerformAction(cancel, kAXPressAction as CFString)
                }
            }
            let controls = nodes(sheet)
            guard let time = unique(controls.filter { string($0, "AXRole") == "AXDateTimeArea" }),
                  let label = unique(controls.filter { string($0, "AXRole") == "AXTextField" }),
                  let save = element("AXDefaultButton", in: sheet) else {
                throw Failure("无法识别时钟的闹钟设置控件。")
            }
            try setValue(alarm.date as CFDate, on: time)
            try setValue(alarm.title as CFString, on: label)
            let days = controls.filter { string($0, "AXRole") == "AXCheckBox" && string($0, "AXSubrole") == "AXToggle" }
            guard days.count == 7 else { throw Failure("无法核对时钟的闹钟重复设置。") }
            let checkedDays: [Bool]
            switch alarm.cycle {
            case .daily:
                checkedDays = Array(repeating: true, count: days.count)
            case .weekly:
                guard let order = weekdayOrder(days) else {
                    throw Failure("无法根据时钟的日期标签确认每周重复规则。")
                }
                checkedDays = order.map { $0 == alarm.weekday }
            case nil:
                checkedDays = Array(repeating: false, count: days.count)
            }
            for (day, checked) in zip(days, checkedDays) where selected(day) != checked {
                try action(day)
            }
            _ = try await wait("时钟没有保留闹钟重复规则。") {
                zip(days, checkedDays).allSatisfy { selected($0.0) == $0.1 } ? true : nil
            }
            guard let value = attribute("AXValue", in: time) as? Date,
                  Calendar.current.component(.hour, from: value) == alarm.hour,
                  Calendar.current.component(.minute, from: value) == alarm.minute,
                  string(label, "AXValue") == alarm.title else {
                throw Failure("时钟没有保留闹钟的时间或名称。")
            }
            try alarm.verifyNext()
            try action(save)
            saved = true
            let entry = try await wait("时钟收到了保存操作，但暂时无法确认闹钟。请先在时钟里查看。", afterCommit: true) {
                let current = entries(.alarm, in: window)
                return unique(current.filter { candidate in
                    candidate.title == alarm.title && candidate.enabled
                        && current.filter { $0.id == candidate.id }.count > existing.filter { $0.id == candidate.id }.count
                }.reduce(into: [String: Entry]()) { $0[$1.id] = $1 }.values.map { $0 })
            }
            return Entry(id: entry.id, title: alarm.title, detail: alarm.summary, row: entry.row)
        }

        func cancel(_ kind: Kind, id: String?, title: String?, in window: AXUIElement) async throws -> Entry {
            let matches = try await awaitEntries(kind, in: window).filter { entry in
                (id == nil || entry.id == id) && (title == nil || entry.title == title)
            }
            guard let entry = matches.first else { throw Failure("时钟中没有匹配的\(kind.title)。") }
            guard matches.count == 1 else { throw Failure("时钟里有多个匹配项，请用名称和编号明确指定。") }
            var rawActions: CFArray?
            AXUIElementCopyActionNames(entry.row, &rawActions)
            let names = rawActions as? [String] ?? []
            let deleteTitles = kind == .timer ? ["delete", "删除"]
                : ["delete alarm", "删除闹钟", clockText("DELETE_ALARM_MENU").lowercased()]
            guard let deletion = unique(names.filter { candidate in
                guard let first = candidate.split(separator: "\n").first, first.hasPrefix("Name:") else { return false }
                return deleteTitles.contains(first.dropFirst(5).lowercased())
            }) else {
                throw Failure("无法确认这个时钟项目的取消操作。")
            }
            try action(entry.row, deletion)
            _ = try await wait("时钟未确认项目已经取消。", afterCommit: true) { () -> Bool? in
                guard let fresh = visibleEntries(kind, in: window) else { return nil }
                return fresh.contains(where: { $0.id == entry.id }) ? nil : true
            }
            return .init(id: entry.id, title: entry.title, detail: "", row: entry.row)
        }

        private func dismissTimerSheet(_ sheet: AXUIElement) {
            if let button = timerSheetActions(sheet)?.cancel {
                AXUIElementPerformAction(button, kAXPressAction as CFString)
            }
        }

        private func timerSheetActions(_ sheet: AXUIElement) -> (cancel: AXUIElement, start: AXUIElement)? {
            let cancelTitles = ["Cancel", "取消", clockText("CANCEL")]
            let groups = nodes(sheet).compactMap { group -> (AXUIElement, AXUIElement)? in
                guard string(group, "AXRole") == "AXGroup" else { return nil }
                let contents = children(group)
                guard contents.count == 3, contents.filter({ string($0, "AXRole") == "AXHeading" }).count == 1 else { return nil }
                let buttons = contents.filter { string($0, "AXRole") == "AXButton" }
                guard buttons.count == 2, let cancel = unique(buttons.filter({
                    cancelTitles.contains(string($0, "AXDescription")) || cancelTitles.contains(string($0, "AXTitle"))
                })), let start = buttons.first(where: { !CFEqual($0, cancel) }) else { return nil }
                return (cancel, start)
            }
            return unique(groups)
        }

        private func weekdayOrder(_ controls: [AXUIElement]) -> [Int]? {
            func normalize(_ title: String) -> String {
                title.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines)).lowercased()
            }
            let actual = controls.map { normalize(string($0, "AXTitle")) }
            let locales = [Locale.current.identifier, "zh_CN", "en"] + Locale.preferredLanguages
            var possible: Set<[Int]> = []
            for locale in locales {
                var calendar = Calendar(identifier: .gregorian)
                calendar.locale = Locale(identifier: locale)
                for names in [calendar.weekdaySymbols, calendar.shortWeekdaySymbols, calendar.veryShortWeekdaySymbols,
                              calendar.standaloneWeekdaySymbols, calendar.shortStandaloneWeekdaySymbols,
                              calendar.veryShortStandaloneWeekdaySymbols] where names.count == 7 {
                    let symbols = names.map(normalize)
                    for offset in 0..<7 where (0..<7).map({ symbols[($0 + offset) % 7] }) == actual {
                        possible.insert((0..<7).map { ($0 + offset) % 7 + 1 })
                    }
                }
            }
            return possible.count == 1 ? possible.first : nil
        }

        private func clockText(_ key: String) -> String {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: PiriSystemTimers.clockBundleID)
                .flatMap(Bundle.init(url:))?.localizedString(forKey: key, value: nil, table: nil) ?? key
        }

        private func setTimerDuration(_ seconds: Int, picker: AXUIElement) async throws {
            let sliders = children(picker).filter { string($0, "AXRole") == "AXSlider" }
            guard sliders.count == 3, durationValues(in: picker) != nil else {
                throw Failure("无法读出时钟计时器的时、分、秒。")
            }
            let goal = [seconds / 3600, seconds / 60 % 60, seconds % 60]
            for (index, slider) in sliders.enumerated() {
                guard let values = durationValues(in: picker) else { throw Failure("计时器设置已关闭。") }
                let difference = goal[index] - values[index]
                if difference == 0 { continue }
                try action(slider)
                try await Task.sleep(for: .milliseconds(100))
                let step = difference > 0 ? 1 : -1
                let command = step > 0 ? "AXIncrement" : "AXDecrement"
                for offset in 1...abs(difference) {
                    try action(slider, command)
                    let expected = values[index] + offset * step
                    _ = try await wait("时钟没有更新计时时长。", timeout: .milliseconds(420)) {
                        durationValues(in: picker)?[index] == expected ? true : nil
                    }
                }
            }
        }

        private func durationValues(in picker: AXUIElement) -> [Int]? {
            let original = string(picker, "AXValue").split(separator: ":")
            let values = original.compactMap { component -> Int? in
                let digits = component.compactMap(\.wholeNumberValue)
                return digits.isEmpty ? nil : digits.reduce(0) { $0 * 10 + $1 }
            }
            return values.count == 3 ? values : nil
        }

        private func segment(_ kind: Kind, in window: AXUIElement) -> AXUIElement? {
            guard let toolbar = toolbar(in: window),
                  let group = unique(nodes(toolbar).filter { string($0, "AXRole") == "AXRadioGroup" }) else { return nil }
            let tabs = children(group)
            guard tabs.count == 4, tabs.allSatisfy({ string($0, "AXSubrole") == "AXSegment" }) else { return nil }
            return tabs[kind.segment]
        }

        private func toolbar(in window: AXUIElement) -> AXUIElement? {
            unique(children(window).filter { string($0, "AXRole") == "AXToolbar" })
        }

        private func toolbarAdd(in window: AXUIElement) throws -> AXUIElement {
            guard let toolbar = toolbar(in: window),
                  let button = unique(children(toolbar).filter { string($0, "AXRole") == "AXMenuButton" }) else {
                throw Failure("找不到时钟的添加按钮。")
            }
            return button
        }

        private func action(_ element: AXUIElement, _ name: String = "AXPress") throws {
            try check()
            guard AXUIElementPerformAction(element, name as CFString) == .success else {
                throw Failure("时钟未接受该操作。请确认时钟窗口已打开。")
            }
        }

        private func setValue(_ value: CFTypeRef, on element: AXUIElement) throws {
            try check()
            guard AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, value) == .success else {
                throw Failure("时钟未接受输入。")
            }
        }

        private func check() throws {
            guard valid(), !Task.isCancelled else { throw CancellationError() }
        }

        private func wait<T>(_ failure: String, timeout: Duration = .seconds(2), afterCommit: Bool = false,
                             _ read: () -> T?) async throws -> T {
            let deadline = ContinuousClock.now + timeout
            repeat {
                try check()
                if let value = read() { return value }
                try await Task.sleep(for: .milliseconds(afterCommit ? 35 : 45))
            } while ContinuousClock.now < deadline
            throw Failure(failure)
        }

        private func selected(_ element: AXUIElement) -> Bool {
            let value = attribute("AXValue", in: element)
            return (value as? NSNumber)?.boolValue == true || value as? String == "1"
        }

        private func unique<T>(_ values: [T]) -> T? { values.count == 1 ? values[0] : nil }

        private func item(_ identifier: String, in root: AXUIElement) -> AXUIElement? {
            unique(nodes(root).filter { string($0, "AXIdentifier") == identifier })
        }

        private func nodes(_ element: AXUIElement, depth: Int = 0) -> [AXUIElement] {
            guard depth < 12 else { return [] }
            return [element] + children(element).flatMap { nodes($0, depth: depth + 1) }
        }

        private func children(_ element: AXUIElement, _ key: String = "AXChildren") -> [AXUIElement] {
            attribute(key, in: element) as? [AXUIElement] ?? []
        }

        private func element(_ name: String, in root: AXUIElement) -> AXUIElement? {
            guard let raw = attribute(name, in: root), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
            return (raw as! AXUIElement)
        }

        private func string(_ element: AXUIElement, _ key: String) -> String {
            attribute(key, in: element) as? String ?? ""
        }

        private func attribute(_ name: String, in element: AXUIElement) -> CFTypeRef? {
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return nil }
            return raw
        }
    }
}

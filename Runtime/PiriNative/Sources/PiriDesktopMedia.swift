import AppKit
import ApplicationServices

/// Controls third-party desktop players within the selected process and checks the player after each action.
@MainActor
enum PiriDesktopMedia {
    fileprivate static let bilibili = "com.bilibili.bilibiliPC"
    fileprivate static let netease = "com.netease.163music"

    fileprivate enum Failure: LocalizedError {
        case accessibility, missingPlayer, missingTimeline, rejected, unconfirmed
        case screenRecording, playerWindowUnavailable, playbackMetadataUnavailable

        var errorDescription: String? {
            switch self {
            case .accessibility: "控制桌面播放器需要辅助功能权限。"
            case .missingPlayer: "当前窗口没有可控制的播放器。"
            case .missingTimeline: "无法读到当前媒体的进度条。"
            case .rejected: "当前播放器未接受操作。"
            case .unconfirmed: "无法确认播放器已执行操作。"
            case .screenRecording: "读取网易云歌名和歌手需要屏幕录制权限。"
            case .playerWindowUnavailable: "网易云播放器窗口已关闭或当前不可见。"
            case .playbackMetadataUnavailable: "已找到网易云播放器窗口，暂未读出底栏的曲目信息或播放状态。"
            }
        }
    }

    static func supports(_ app: NSRunningApplication) -> Bool {
        app.bundleIdentifier == bilibili || app.bundleIdentifier == netease
    }

    /// Reads only the recorded window, without activation, pointer movement, or playback changes.
    static func netEasePlayback(in app: NSRunningApplication, windowID: Int,
                                valid: @escaping @MainActor () -> Bool) async -> DesktopMusicEvidence.Playback? {
        guard valid(), !Task.isCancelled, CGPreflightScreenCaptureAccess(),
              app.bundleIdentifier == netease, let started = app.desktopProcessStart, !app.isTerminated,
              let number = CGWindowID(exactly: windowID), number != kCGNullWindowID else { return nil }
        let pid = app.processIdentifier
        func windowBounds() -> CGRect? {
            guard !app.isTerminated, app.desktopProcessStart == started,
                  let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, number) as? [[String: Any]],
                  let window = windows.first(where: {
                      $0[kCGWindowNumber as String] as? Int == windowID
                          && $0[kCGWindowOwnerPID as String] as? Int == Int(pid)
                  }), let bounds = window[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard let bounds = windowBounds(),
              let pixels = try? await ClaudexDesktopClient.capture(pid: pid, started: started, windowID: windowID,
                                                                  bounds: bounds, maximumEdge: 1920, scale: 2,
                                                                  timeout: .milliseconds(1400)),
              valid(), !Task.isCancelled else { return nil }
        let evidence = await DesktopMusicEvidence.readPlayback(pixels, scale: CGFloat(pixels.width) / bounds.width)
        guard valid(), !Task.isCancelled, windowBounds() == bounds else { return nil }
        return evidence
    }

    static func perform(_ operation: PiriMediaOperation, in app: NSRunningApplication,
                        windowID: Int? = nil,
                        valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        if operation == .status, app.bundleIdentifier == netease {
            return try await netEaseStatus(in: app, windowID: windowID, valid: valid)
        }
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        guard supports(app), let launch = app.launchDate else { throw Failure.missingPlayer }
        let pid = app.processIdentifier
        let stillCurrent: @MainActor () -> Bool = {
            valid() && !Task.isCancelled && !app.isTerminated && app.launchDate == launch
        }
        guard stillCurrent() else { throw CancellationError() }
        let accessibility = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(accessibility, 0.12)
        if app.bundleIdentifier == bilibili {
            guard let selected = player(in: accessibility) else { throw Failure.missingPlayer }
            switch operation {
            case .seek, .skip, .pause, .resume:
                let origin: SeekOrigin?
                if let timeline = selected.timeline {
                    let state = try await selected.playbackBeforeOperation(valid: stillCurrent)
                    origin = SeekOrigin(position: timeline.position, duration: timeline.duration, state: state)
                } else {
                    origin = nil
                }
                let previousApp = NSWorkspace.shared.frontmostApplication
                let needsActivation = previousApp?.processIdentifier != pid
                defer {
                    if needsActivation, app.isActive, let previousApp, !previousApp.isTerminated {
                        _ = previousApp.activate()
                    }
                }
                if needsActivation {
                    guard app.activate() else { throw Failure.rejected }
                    for _ in 0..<8 {
                        try await wait(.milliseconds(30), valid: stillCurrent)
                        if app.isActive { break }
                    }
                }
                guard stillCurrent(), app.isActive,
                      AXUIElementPerformAction(selected.window, kAXRaiseAction as CFString) == .success else {
                    throw Failure.rejected
                }
                try await wait(.milliseconds(45), valid: stillCurrent)
                guard let raised = player(inWindow: selected.window) else { throw Failure.missingPlayer }
                return try await operateBilibili(operation, source: raised, application: accessibility, pid: pid, origin: origin) {
                    stillCurrent() && app.isActive
                }
            case .status:
                return try await operateBilibili(operation, source: selected, application: accessibility, pid: pid, valid: stillCurrent)
            }
        }
        return try await operateNetEase(operation, ax: accessibility, app: app, valid: stillCurrent)
    }

    private struct SeekOrigin {
        let position: Double
        let duration: Double
        let state: PiriMediaReceipt
    }

    static func performBilibili(_ operation: PiriMediaOperation, in app: NSRunningApplication, window: AXUIElement,
                                content: AXUIElement? = nil,
                                valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard AXIsProcessTrusted() else { throw Failure.accessibility }
        let pid = app.processIdentifier
        var owner: pid_t = 0
        guard AXUIElementGetPid(window, &owner) == .success, pid == owner, let launch = app.launchDate,
              !flag(window, kAXMinimizedAttribute), let selected = player(inWindow: window, content: content) else {
            throw Failure.missingPlayer
        }
        let accessibility = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(accessibility, 0.12)
        return try await operateBilibili(operation, source: selected, application: accessibility, pid: pid) {
            valid() && !Task.isCancelled && !app.isTerminated && app.launchDate == launch
        }
    }

    @MainActor private struct BilibiliPlayer {
        let window: AXUIElement
        let root: AXUIElement
        let playButton: AXUIElement
        let timeControl: AXUIElement
        let explicitState: AXUIElement?

        var title: String? { string(window, kAXTitleAttribute) }
        var timeLabel: AXUIElement? { children(timeControl).first { classes($0).contains("bpx-player-ctrl-time-label") } }
        var timeField: AXUIElement? { children(timeControl).first { string($0, kAXRoleAttribute) == kAXTextFieldRole } }
        var browserPauseState: Bool? {
            guard let explicitState else { return nil }
            let states = classes(explicitState)
            guard states.contains("bpx-player-container") else { return nil }
            return states.contains("bpx-state-paused")
        }
        var timeline: (position: Double, duration: Double)? {
            guard let timeLabel else { return nil }
            let labels = children(timeLabel).compactMap { string($0, kAXValueAttribute) }
            let times = labels.compactMap { seconds($0) }
            guard labels.contains("/"), times.count == 2, times[1] > 0, times[0] <= times[1] else { return nil }
            return (times[0], times[1])
        }

        func playbackBeforeOperation(valid: @MainActor () -> Bool) async throws -> PiriMediaReceipt {
            if let paused = browserPauseState, let timeline {
                return .init(title: title, position: timeline.position, isPaused: paused)
            }
            return try await observedPlayback(valid: valid)
        }

        func pausedAfterSeek(valid: @MainActor () -> Bool) async throws -> Bool {
            guard browserPauseState != nil else {
                guard let paused = try await observedPlayback(valid: valid).isPaused else { throw Failure.unconfirmed }
                return paused
            }
            // The browser may clear its paused class just after accepting a timestamp.
            let deadline = ContinuousClock.now.advanced(by: .milliseconds(250))
            while ContinuousClock.now < deadline {
                if browserPauseState == false { return false }
                try await wait(.milliseconds(50), valid: valid)
            }
            if let paused = browserPauseState { return paused }
            guard let paused = try await observedPlayback(valid: valid).isPaused else { throw Failure.unconfirmed }
            return paused
        }

        func observedPlayback(expecting paused: Bool? = nil,
                              valid: @MainActor () -> Bool) async throws -> PiriMediaReceipt {
            guard let baseline = timeline else { throw Failure.missingTimeline }
            let initialTitle = title
            var lastPosition = baseline.position
            var lastAdvance = ContinuousClock.now
            let deadline = lastAdvance.advanced(by: .seconds(2))
            while ContinuousClock.now < deadline {
                guard title == initialTitle, let actual = timeline,
                      actual.duration == baseline.duration else {
                    throw Failure.unconfirmed
                }
                let browserPaused = browserPauseState
                if paused != false, browserPaused == true {
                    return .init(title: initialTitle, position: actual.position, isPaused: true)
                }
                // The web player can display the previous whole second again when it pauses.
                guard actual.position >= lastPosition - 1 else { throw Failure.unconfirmed }
                if actual.position > lastPosition {
                    if paused != true, browserPaused != true {
                        return .init(title: initialTitle, position: actual.position, isPaused: false)
                    }
                    lastPosition = actual.position
                    lastAdvance = .now
                }
                if paused != false, browserPaused == nil,
                   lastAdvance.duration(to: .now) >= .milliseconds(1_150) {
                    return .init(title: initialTitle, position: actual.position, isPaused: true)
                }
                try await wait(.milliseconds(75), valid: valid)
            }
            throw Failure.unconfirmed
        }
    }

    private static func player(in ax: AXUIElement) -> BilibiliPlayer? {
        let windows = elements(ax, kAXWindowsAttribute).filter { !flag($0, kAXMinimizedAttribute) }
        let preferred = [element(ax, kAXFocusedWindowAttribute), element(ax, kAXMainWindowAttribute)]
            .compactMap { $0 }.filter { windows.contains($0) }
        for window in preferred {
            if let player = player(inWindow: window) { return player }
        }
        let players = windows.filter { !preferred.contains($0) }.compactMap { player(inWindow: $0) }
        return players.count == 1 ? players[0] : nil
    }

    private static func player(inWindow window: AXUIElement, content: AXUIElement? = nil) -> BilibiliPlayer? {
        guard let root = descendants(content ?? window, limit: 220).first(where: {
            string($0, kAXDescriptionAttribute) == "哔哩哔哩播放器" || classes($0).contains("bpx-player-primary-area")
        }) else { return nil }
        let controls = descendants(root, limit: 180)
        guard let toggle = controls.first(where: { classes($0).contains("bpx-player-ctrl-play") }),
              let time = controls.first(where: { classes($0).contains("bpx-player-ctrl-time") }),
              flag(toggle, kAXEnabledAttribute) else { return nil }
        let parent = element(root, kAXParentAttribute)
        return BilibiliPlayer(window: window, root: root, playButton: toggle, timeControl: time,
                              explicitState: content == nil ? nil : parent)
    }

    private static func operateBilibili(_ operation: PiriMediaOperation, source: BilibiliPlayer,
                                        application: AXUIElement, pid: pid_t, origin: SeekOrigin? = nil,
                                        valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        let title = source.title
        guard valid() else { throw CancellationError() }
        switch operation {
        case .status:
            return try await source.observedPlayback(valid: valid)
        case .pause, .resume:
            let paused = operation == .pause
            let initial = try await source.playbackBeforeOperation(valid: valid)
            if initial.isPaused == paused { return initial }
            guard valid(), source.title == title else { throw CancellationError() }
            try press(source.playButton)
            return try await source.observedPlayback(expecting: paused, valid: valid)
        case .seek, .skip:
            let native = source.explicitState == nil
            if native, let openField = nativeTimeField(in: source) {
                try await focusNativeTimeField(openField, in: source, application: application, valid: valid)
                try blurNativeTimeField(in: source)
                for _ in 0..<6 {
                    try await wait(.milliseconds(40), valid: valid)
                    if source.timeline != nil { break }
                }
            }
            guard let initial = source.timeline, let label = source.timeLabel else { throw Failure.missingTimeline }
            if let origin, origin.duration != initial.duration || origin.state.title != title { throw Failure.unconfirmed }
            let target = try targetPosition(operation, position: origin?.position ?? initial.position, duration: initial.duration)
            let previous: PiriMediaReceipt
            if let origin { previous = origin.state }
            else { previous = try await source.playbackBeforeOperation(valid: valid) }
            if abs(target - initial.position) < 0.5 { return previous }
            guard valid(), source.title == title else { throw CancellationError() }
            try press(label)
            defer {
                // If the native timestamp editor failed to commit, leave the playhead visible.
                // Focus a neighboring control without pressing it, which closes the time editor.
                if native, valid(), source.title == title, let field = nativeTimeField(in: source),
                   nativeTimeFieldIsFocused(field, in: source, application: application) {
                    try? blurNativeTimeField(in: source)
                }
            }
            var focusedField: AXUIElement?
            for _ in 0..<7 {
                try await wait(.milliseconds(25), valid: valid)
                let candidate = native ? nativeTimeField(in: source) : source.timeField
                if let field = candidate, native || flag(field, kAXFocusedAttribute) {
                    focusedField = field
                    break
                }
            }
            guard let field = focusedField, source.title == title else { throw Failure.rejected }
            if native {
                try await focusNativeTimeField(field, in: source, application: application, valid: valid)
            } else if element(application, kAXFocusedUIElementAttribute) != field {
                guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
                    throw Failure.rejected
                }
            }
            let destination = timestamp(Int(target))
            let originalValue = string(field, kAXValueAttribute)
            guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, destination as CFString) == .success else {
                throw Failure.rejected
            }
            for _ in 0..<7 {
                try await wait(.milliseconds(25), valid: valid)
                if string(field, kAXValueAttribute) == destination { break }
            }
            let focusMatches = native ? nativeTimeFieldIsFocused(field, in: source, application: application)
                : flag(field, kAXFocusedAttribute) && element(application, kAXFocusedUIElementAttribute) == field
            let editedValue = string(field, kAXValueAttribute)
            // The desktop renderer can report its previous AXValue until Return. The sought
            // position is always checked against the real playback clock after the commit.
            guard source.title == title, source.timeField == field, focusMatches,
                  editedValue == destination || (native && editedValue == originalValue) else { throw Failure.unconfirmed }
            try timestampKey(36, pid: pid)
            for _ in 0..<16 {
                try await wait(.milliseconds(60), valid: valid)
                guard source.title == title else { throw Failure.unconfirmed }
                if let actual = source.timeline, actual.duration == initial.duration, abs(actual.position - target) <= 1.0 {
                    if previous.isPaused == true, try await !source.pausedAfterSeek(valid: valid) {
                        guard valid(), source.title == title else { throw CancellationError() }
                        try press(source.playButton)
                        let restored = try await source.observedPlayback(expecting: true, valid: valid)
                        guard let final = restored.position, abs(final - target) <= 2,
                              source.title == title else { throw Failure.unconfirmed }
                        return restored
                    }
                    return .init(title: title, position: actual.position, isPaused: previous.isPaused)
                }
            }
        }
        throw Failure.unconfirmed
    }

    private static func nativeTimeField(in source: BilibiliPlayer) -> AXUIElement? {
        guard let field = source.timeField, classes(field).contains("bpx-player-ctrl-time-seek") else { return nil }
        return field
    }

    private static func focusNativeTimeField(_ field: AXUIElement, in source: BilibiliPlayer,
                                             application: AXUIElement, valid: @MainActor () -> Bool) async throws {
        guard valid(), nativeTimeField(in: source) == field else { throw CancellationError() }
        if nativeTimeFieldIsFocused(field, in: source, application: application) { return }
        guard AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
            throw Failure.rejected
        }
        for _ in 0..<7 {
            try await wait(.milliseconds(25), valid: valid)
            guard nativeTimeField(in: source) == field else { throw Failure.rejected }
            if nativeTimeFieldIsFocused(field, in: source, application: application) { return }
        }
        throw Failure.rejected
    }

    private static func nativeTimeFieldIsFocused(_ field: AXUIElement, in source: BilibiliPlayer,
                                                 application: AXUIElement) -> Bool {
        guard flag(field, kAXFocusedAttribute), element(field, kAXWindowAttribute) == source.window else { return false }
        // The standalone Electron app can omit its application-wide focus attribute even
        // while reporting a focused renderer field in the exact player window.
        let focused = element(application, kAXFocusedUIElementAttribute)
        return focused == nil || focused == field
    }

    private static func blurNativeTimeField(in source: BilibiliPlayer) throws {
        guard AXUIElementSetAttributeValue(source.playButton, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
            throw Failure.rejected
        }
    }

    private static func timestampKey(_ key: CGKeyCode, pid: pid_t) throws {
        let source = CGEventSource(stateID: .privateState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { throw Failure.rejected }
        down.postToPid(pid)
        up.postToPid(pid)
    }

    private static func netEaseStatus(in app: NSRunningApplication, windowID: Int?,
                                     valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard valid(), !Task.isCancelled else { throw CancellationError() }
        guard !app.isTerminated, let started = app.desktopProcessStart else { throw Failure.missingPlayer }
        let window = netEasePlayerWindow(in: app, matching: windowID)
        if windowID != nil, window == nil { throw Failure.playerWindowUnavailable }

        let recorded: DesktopMusicEvidence.Playback?
        let canCapture = CGPreflightScreenCaptureAccess()
        if let window, canCapture {
            recorded = await netEasePlayback(in: app, windowID: window.windowID, valid: valid)
        } else {
            recorded = nil
        }
        guard valid(), !Task.isCancelled, !app.isTerminated, app.desktopProcessStart == started else {
            throw CancellationError()
        }

        let paused: Bool?
        switch recorded?.transport {
        case .playing: paused = false
        case .paused: paused = true
        case .unknown, nil:
            if AXIsProcessTrusted() {
                let accessibility = AXUIElementCreateApplication(app.processIdentifier)
                AXUIElementSetMessagingTimeout(accessibility, 0.12)
                paused = netEaseTransport(accessibility)?.paused
            } else {
                paused = nil
            }
        }

        let playback: PiriDesktopPlayback?
        if let track = recorded?.track, let window {
            playback = PiriDesktopPlayback(window: window, track: track)
        } else {
            playback = nil
        }
        guard playback != nil || paused != nil else {
            if !canCapture { throw Failure.screenRecording }
            if window == nil { throw Failure.playerWindowUnavailable }
            throw Failure.playbackMetadataUnavailable
        }
        let note: PiriMediaReceipt.MetadataNote?
        if playback != nil { note = nil }
        else if !canCapture { note = .screenRecordingRequired }
        else if window == nil { note = .windowUnavailable }
        else { note = .unreadable }
        return .init(title: playback?.track.title, position: nil, isPaused: paused,
                     desktopPlayback: playback, metadataNote: note)
    }

    private static func netEasePlayerWindow(in app: NSRunningApplication, matching windowID: Int?) -> PiriDesktopWindow? {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier),
                  window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? Int, windowID == nil || windowID == id,
                  let dictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.width >= 400, bounds.height >= 260 else { continue }
            return PiriDesktopWindow(app: app, windowID: id)
        }
        return nil
    }

    private static func operateNetEase(_ operation: PiriMediaOperation, ax: AXUIElement, app: NSRunningApplication,
                                       valid: @escaping @MainActor () -> Bool) async throws -> PiriMediaReceipt {
        guard let transport = netEaseTransport(ax) else { throw Failure.missingPlayer }
        switch operation {
        case .status:
            return .init(title: nil, position: nil, isPaused: transport.paused)
        case .pause, .resume:
            let paused = operation == .pause
            if transport.paused != paused {
                guard valid() else { throw CancellationError() }
                try press(transport.element)
                for _ in 0..<12 {
                    try await wait(.milliseconds(55), valid: valid)
                    if netEaseTransport(ax)?.paused == paused { return .init(title: nil, position: nil, isPaused: paused) }
                }
                throw Failure.unconfirmed
            }
            return .init(title: nil, position: nil, isPaused: paused)
        case .seek, .skip:
            return try await PiriNetEaseTimeline.seek(operation, in: app, paused: {
                netEaseTransport(ax)?.paused
            }, valid: valid)
        }
    }

    fileprivate static func netEaseTransport(_ ax: AXUIElement) -> (element: AXUIElement, paused: Bool)? {
        let controls = ["控制", "控制項", "Controls", "Control"]
        let play = ["播放", "Play"]
        let pause = ["暂停", "暫停", "Pause"]
        guard let menu = element(ax, kAXMenuBarAttribute),
              let group = children(menu).first(where: { controls.contains(string($0, kAXTitleAttribute) ?? "") }),
              let toggle = descendants(group, limit: 22).first(where: {
                  (play + pause).contains(string($0, kAXTitleAttribute) ?? "") && flag($0, kAXEnabledAttribute)
              }) else { return nil }
        return (toggle, play.contains(string(toggle, kAXTitleAttribute) ?? ""))
    }

    static func targetPosition(_ operation: PiriMediaOperation, position: Double, duration: Double) throws -> Double {
        let target: Double
        switch operation {
        case .seek(let requested):
            guard requested >= 0, requested < duration else { throw Failure.rejected }
            target = requested
        case .skip(let delta): target = position + delta
        default: throw Failure.rejected
        }
        guard target.isFinite, duration.isFinite, duration > 0 else { throw Failure.missingTimeline }
        // Reaching the very last sample can advance the play queue instead of seeking.
        return min(max(0, target.rounded()), max(0, duration.rounded(.down) - 1))
    }

    nonisolated static func seconds(_ text: String) -> Double? {
        let fields = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(fields.count), let leading = fields.first, (1...3).contains(leading.count),
              fields.dropFirst().allSatisfy({ $0.count == 2 }),
              fields.allSatisfy({ $0.utf8.allSatisfy { (48...57).contains($0) } }) else { return nil }
        let values = fields.compactMap { Int($0) }
        guard values.count == fields.count, values.dropFirst().allSatisfy({ $0 < 60 }) else { return nil }
        return Double(values.reduce(0) { $0 * 60 + $1 })
    }

    private static func timestamp(_ total: Int) -> String {
        let hours = total / 3600
        let minutes = total / 60 % 60
        let seconds = total % 60
        return hours > 0 ? String(format: "%02d:%02d:%02d", hours, minutes, seconds) : String(format: "%02d:%02d", minutes, seconds)
    }

    static func wait(_ duration: Duration, valid: @MainActor () -> Bool) async throws {
        try await Task.sleep(for: duration)
        guard valid() else { throw CancellationError() }
    }

    private static func press(_ element: AXUIElement) throws {
        guard AXUIElementPerformAction(element, kAXPressAction as CFString) == .success else { throw Failure.rejected }
    }

    private static func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result
    }

    private static func element(_ node: AXUIElement, _ attribute: String) -> AXUIElement? {
        guard let result = value(node, attribute), CFGetTypeID(result) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(result, to: AXUIElement.self)
    }

    private static func elements(_ node: AXUIElement, _ attribute: String) -> [AXUIElement] {
        value(node, attribute) as? [AXUIElement] ?? []
    }

    private static func children(_ node: AXUIElement) -> [AXUIElement] { elements(node, kAXChildrenAttribute) }
    private static func string(_ node: AXUIElement, _ attribute: String) -> String? { value(node, attribute) as? String }
    private static func flag(_ node: AXUIElement, _ attribute: String) -> Bool { (value(node, attribute) as? Bool) ?? false }
    private static func classes(_ node: AXUIElement) -> [String] { value(node, "AXDOMClassList") as? [String] ?? [] }

    private static func descendants(_ node: AXUIElement, limit: Int) -> [AXUIElement] {
        var pending = Array(children(node).prefix(limit).reversed())
        var found: [AXUIElement] = []
        while let next = pending.popLast(), found.count < limit {
            found.append(next)
            let capacity = limit - found.count
            pending.append(contentsOf: children(next).prefix(capacity).reversed())
        }
        return found
    }

}

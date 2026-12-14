import AppKit

/// Conversation continuity preserves the source window, never a previous frame or control reference.
struct PiriDesktopWindow: Equatable, Sendable {
    let bundleID: String
    let name: String
    let pid: pid_t
    let processStart: Date
    let windowID: Int
}

extension PiriDesktopWindow {
    @MainActor init?(app: NSRunningApplication, windowID: Int) {
        guard windowID > 0, !app.isTerminated, let bundleID = app.bundleIdentifier,
              let processStart = app.desktopProcessStart else { return nil }
        self.bundleID = bundleID
        self.name = app.localizedName ?? bundleID
        self.pid = app.processIdentifier
        self.processStart = processStart
        self.windowID = windowID
    }

    @MainActor var application: NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.bundleIdentifier == bundleID, app.desktopProcessStart == processStart else { return nil }
        return app
    }
}

struct PiriDesktopPlayback: Sendable {
    struct Track: Sendable { let title: String; let artist: String }
    let window: PiriDesktopWindow
    let track: Track
    let observedAt: Date

    init(window: PiriDesktopWindow, track: Track, observedAt: Date = .now) {
        self.window = window
        self.track = track
        self.observedAt = observedAt
    }
}

enum PiriDesktopScope: String {
    case foreground, conversation

    static func requested(in request: String) -> Self? {
        let text = request.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        let previous = #"(?:刚才|刚刚|上一步|上次|之前|上一轮)(?:的|打开的|操作的|看的)?(?:那个|这个)?(?:窗口|界面|应用|客户端)|\b(?:previous|last|same)\s+(?:app|window)\b"#
        let current = #"(?:当前|前台|正在打开的)(?:的)?(?:窗口|界面|应用|客户端)|\b(?:current|frontmost|active)\s+(?:app|window)\b"#
        if text.range(of: current, options: .regularExpression) != nil { return .foreground }
        if text.range(of: previous, options: .regularExpression) != nil { return .conversation }
        return nil
    }
}

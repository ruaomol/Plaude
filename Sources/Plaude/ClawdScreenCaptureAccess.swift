import AppKit
import ScreenCaptureKit
import PiKit

/// The legacy preflight is advisory; a real ScreenCaptureKit frame is decisive.
@MainActor final class ClawdScreenCaptureAccess {
    static let shared = ClawdScreenCaptureAccess()
    static let unavailable = "macOS 拒绝了此次画面捕获。请在录屏设置中检查当前 Plaude 的授权记录。"
    private let preflight: () -> Bool
    private let capture: () async throws -> Void
    init(preflight: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() }, capture: @escaping () async throws -> Void = { try await ClawdScreenCaptureAccess.captureOwnedWindow() }) {
        self.preflight = preflight; self.capture = capture
    }
    var systemHint: Bool { preflight() }
    func verifyWindow() async throws {
        try Task.checkCancellation()
        try await capture()
        try Task.checkCancellation()
    }
    static func verificationWindow(main: NSWindow?, windows: [NSWindow]) -> NSWindow? {
        // A visible app can have no mainWindow while another app is active.
        // Check an existing owned document window without taking focus.
        func usable(_ window: NSWindow) -> Bool {
            window.isVisible && !window.isMiniaturized && window.canBecomeMain && !(window is NSPanel) && window.level == .normal && window.windowNumber > 0
        }
        if let main, usable(main) { return main }
        return windows.first(where: usable)
    }
    private static func captureOwnedWindow() async throws {
        guard let number = verificationWindow(main: NSApp.mainWindow, windows: NSApp.orderedWindows)?.windowNumber else { throw RPCError("请先打开 Plaude 窗口再检查授权") }
        let content = try await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true)
        try Task.checkCancellation()
        guard let window = content.windows.first(where:{Int($0.windowID) == number && $0.owningApplication?.processID == getpid()}) else { throw RPCError("请先打开 Plaude 窗口再检查授权") }
        let configuration = SCStreamConfiguration()
        configuration.width = max(1,Int(window.frame.width)); configuration.height = max(1,Int(window.frame.height))
        configuration.showsCursor = false; configuration.capturesAudio = false
        _ = try await SCScreenshotManager.captureImage(contentFilter:SCContentFilter(desktopIndependentWindow:window),configuration:configuration)
    }
    static func isPermissionFailure(_ error: Error) -> Bool {
        let value = error as NSError
        return value.domain == SCStreamErrorDomain && value.code == SCStreamError.Code.userDeclined.rawValue
    }
    static func message(for error: Error) -> String {
        if isPermissionFailure(error) { return unavailable }
        return error.localizedDescription
    }
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
    }
    static func recover() {
        if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences" { return }
        let alert = NSAlert()
        alert.messageText = InterfaceLanguage.text("暂时无法获取画面")
        alert.informativeText = InterfaceLanguage.text(unavailable)
        alert.addButton(withTitle:InterfaceLanguage.text("打开系统设置"))
        alert.addButton(withTitle:InterfaceLanguage.text("稍后"))
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}

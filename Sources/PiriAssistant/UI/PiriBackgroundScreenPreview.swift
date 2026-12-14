import AppKit
import ScreenCaptureKit

/// Local preview only while the user has this panel open.
@MainActor
final class PiriBackgroundScreenPreview: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private var refresh: Task<Void, Never>?

    func show() {
        guard let displayID = PiriVirtualDisplay.activeID else { return }
        if let window, window.isVisible {
            window.orderFrontRegardless()
            return
        }
        let bounds = NSRect(x: 0, y: 0, width: 660, height: 430)
        let panel = NSPanel(contentRect: bounds, styleMask: [.titled, .closable, .resizable, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.title = "Plaude 工作屏"
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.center()

        let imageView = NSImageView(frame: bounds)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        panel.contentView = imageView
        window = panel
        panel.orderFrontRegardless()
        refresh = Task { [weak self, weak panel, weak imageView] in
            do {
                let content = try await SCShareableContent.current
                guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                    panel?.title = "Plaude 工作屏 · 当前画面不可用"
                    return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 900
                config.height = max(1, 900 * display.height / max(display.width, 1))
                config.showsCursor = false
                while !Task.isCancelled, PiriVirtualDisplay.activeID == displayID, panel?.isVisible == true {
                    let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                    guard !Task.isCancelled, PiriVirtualDisplay.activeID == displayID else { break }
                    imageView?.image = NSImage(cgImage: image, size: .zero)
                    try await Task.sleep(for: .milliseconds(450))
                }
                if !Task.isCancelled { self?.window?.close() }
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled {
                    panel?.title = ClaudexDesktopClient.isCaptureDenied(error)
                        ? "Plaude 工作屏 · 请在系统设置中允许屏幕录制" : "Plaude 工作屏 · 无法读取画面"
                }
            }
        }
    }

    func windowWillClose(_ notification: Notification) {
        refresh?.cancel()
        refresh = nil
        window = nil
    }
}

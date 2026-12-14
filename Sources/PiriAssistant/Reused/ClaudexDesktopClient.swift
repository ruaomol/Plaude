import AppKit
import Darwin
import ScreenCaptureKit

extension NSRunningApplication {
    var desktopProcessStart: Date? {
        if let launchDate { return launchDate }
        // LaunchServices can omit the launch date of session apps such as Finder.
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let pid = processIdentifier
        guard pid > 0, proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size,
              info.pbi_pid == UInt32(pid), info.pbi_start_tvsec != 0 else { return nil }
        let start = Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
        return Date(timeIntervalSince1970: start)
    }
}

/// Keep screen capture in the signed host. Never serialize a frame to disk.
@MainActor
enum ClaudexDesktopClient {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func isCaptureDenied(_ error: Error) -> Bool {
        let cause = error as NSError
        return cause.domain == SCStreamErrorDomain && cause.code == SCStreamError.Code.userDeclined.rawValue
    }

    static func validateDeliveredSurface(
        imageWidth: Int, imageHeight: Int, bounds: CGRect,
        reportedScale: (x: Double, y: Double)?, requestedWidth: Int, requestedHeight: Int
    ) -> Bool {
        guard imageWidth > 0, imageHeight > 0, bounds.width > 0, bounds.height > 0,
              requestedWidth > 0, requestedHeight > 0 else { return false }
        let actualX = Double(imageWidth) / Double(bounds.width)
        let actualY = Double(imageHeight) / Double(bounds.height)
        guard actualX.isFinite, actualY.isFinite, actualX > 0, actualY > 0 else { return false }
        // Mirror Claudex orb_computer.py: verify the delivered imageScale matches
        // the true raster-to-window scale and has not been distorted by a child
        // window or crop, without rejecting harmless 1-2px SCK backing alignment.
        if let reportedScale {
            guard reportedScale.x.isFinite, reportedScale.y.isFinite,
                  abs(reportedScale.x - actualX) <= 0.02,
                  abs(reportedScale.y - actualY) <= 0.02 else { return false }
        }
        let maxScale = max(actualX, actualY)
        guard abs(actualX - actualY) <= max(0.02, maxScale * 0.03) else { return false }
        let requestedX = Double(requestedWidth) / Double(bounds.width)
        let requestedY = Double(requestedHeight) / Double(bounds.height)
        let allowedRatioDrift = 0.06
        // Allow SCK backing scale multiples (e.g. Retina 2x) or slight alignment
        // rounding while catching truncated or expanded surfaces.
        let nearRequested = abs(actualX - requestedX) <= max(0.04, requestedX * allowedRatioDrift)
            && abs(actualY - requestedY) <= max(0.04, requestedY * allowedRatioDrift)
        let nearBackingMultiple = [1.0, 2.0].contains { multiple in
            abs(actualX - multiple) <= 0.04 && abs(actualY - multiple) <= 0.04
        }
        return nearRequested || nearBackingMultiple
    }

    static func capture(pid: pid_t, started: Date, windowID: Int, bounds: CGRect,
                        maximumEdge: Int, scale: CGFloat, timeout: Duration = .seconds(10)) async throws -> CGImage {
        let birth = started.timeIntervalSince1970
        guard pid > 0, pid != getpid(), let window = CGWindowID(exactly: windowID), window != 0,
              birth.isFinite, birth > 0,
              bounds.minX.isFinite, bounds.minY.isFinite, bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 60, bounds.height > 60,
              (1...1920).contains(maximumEdge), scale.isFinite, scale > 0, scale <= 2 else {
            throw Failure(message: "桌面取景缺少有效的窗口和画面尺寸。")
        }
        try checkWindow(pid: pid, started: started, window: window, bounds: bounds)
        try Task.checkCancellation()
        let factor = min(scale, CGFloat(maximumEdge) / max(bounds.width, bounds.height))
        let width = max(1, Int((bounds.width * factor).rounded()))
        let height = max(1, Int((bounds.height * factor).rounded()))
        // ScreenCaptureKit may still be waiting on a system dialog when a turn
        // ends. Stop waiting immediately and discard any late frame.
        let (frames, continuation) = AsyncThrowingStream<CGImage, Error>.makeStream()
        let capture = Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                try Task.checkCancellation()
                guard let target = content.windows.first(where: {
                    $0.windowID == window && $0.owningApplication?.processID == pid
                }) else { throw Failure(message: "目标窗口已关闭或不可共享。") }
                try checkWindow(pid: pid, started: started, window: window, bounds: bounds)
                let filter = SCContentFilter(desktopIndependentWindow: target)
                let config = SCStreamConfiguration()
                config.width = width
                config.height = height
                config.showsCursor = false
                config.capturesAudio = false
                config.ignoreShadowsSingleWindow = true
                config.ignoreGlobalClipSingleWindow = true
                config.scalesToFit = true
                config.preservesAspectRatio = false
                if #available(macOS 14.2, *) { config.includeChildWindows = false }
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                try Task.checkCancellation()
                continuation.yield(image)
                continuation.finish()
            } catch {
                continuation.finish(throwing: error)
            }
        }
        let timer = Task {
            try await Task.sleep(for: timeout)
            continuation.finish(throwing: Failure(message: "原生窗口取景超时。"))
        }
        defer {
            timer.cancel()
            capture.cancel()
            continuation.finish()
        }
        var iterator = frames.makeAsyncIterator()
        guard let image = try await iterator.next() else { throw CancellationError() }
        guard validateDeliveredSurface(imageWidth: image.width, imageHeight: image.height, bounds: bounds,
                                      reportedScale: nil, requestedWidth: width, requestedHeight: height) else {
            throw Failure(message: "窗口画面的实际像素大小与目标尺寸不一致。")
        }
        try Task.checkCancellation()
        try checkWindow(pid: pid, started: started, window: window, bounds: bounds)
        return image
    }

    private static func checkWindow(pid: pid_t, started: Date, window: CGWindowID, bounds: CGRect) throws {
        guard let app = NSRunningApplication(processIdentifier: pid),
              !app.isTerminated, app.desktopProcessStart == started,
              let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, window) as? [[String: Any]],
              let row = windows.first(where: {
                  $0[kCGWindowNumber as String] as? Int == Int(window)
                      && $0[kCGWindowOwnerPID as String] as? Int == Int(pid)
              }),
              let current = row[kCGWindowBounds as String] as? NSDictionary,
              CGRect(dictionaryRepresentation: current) == bounds else {
            throw Failure(message: "取景时目标窗口已移动或关闭，请重新观察。")
        }
    }
}

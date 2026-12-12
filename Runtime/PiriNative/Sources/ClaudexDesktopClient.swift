import AppKit
import Darwin
import ImageIO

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

/// Runs Claudex's native window helper using a Piri-owned, bounded subprocess.
@MainActor
enum ClaudexDesktopClient {
    private struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    private struct Response: Decodable {
        let ok: Bool
        let data: Snapshot?
        let error: String?
    }

    private struct CaptureBounds: Decodable {
        let x: CGFloat
        let y: CGFloat
        let width: CGFloat
        let height: CGFloat

        var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
    }

    private struct CaptureScale: Decodable {
        let x: Double
        let y: Double
    }

    private struct Snapshot: Decodable {
        struct Image: Decodable {
            let data: Data
            let mediaType: String
            let width: Int
            let height: Int
        }

        let pid: pid_t
        let processStart: Double
        let windowID: Int
        let bounds: CaptureBounds
        let image: Image
        let imageScale: CaptureScale?

        private enum CodingKeys: String, CodingKey {
            case pid, bounds, image, imageScale
            case processStart = "process_start"
            case windowID = "window_id"
        }
    }

    private static let maximumResponseBytes: UInt64 = 25_000_000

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
        let request: [String: Any] = [
            "action": "capture",
            "pid": Int(pid),
            "process_start": birth,
            "window_id": windowID,
            "expected_bounds": ["x": bounds.minX, "y": bounds.minY, "width": bounds.width, "height": bounds.height],
            "raw_image": true,
            "max_edge": maximumEdge,
            "capture_scale": scale
        ]
        let input = try JSONSerialization.data(withJSONObject: request)
        let (data, status) = try await run(input, timeout: timeout)
        let response = try? JSONDecoder().decode(Response.self, from: data)
        guard status == 0, response?.ok == true, let capture = response?.data else {
            throw Failure(message: response?.error.map { String($0.prefix(350)) } ?? "桌面取景组件没有返回完整的窗口画面。")
        }
        guard capture.pid == pid, capture.processStart == birth, capture.windowID == windowID,
              capture.bounds.rect == bounds else {
            throw Failure(message: "取景回执与原窗口不一致，请重新观察。")
        }

        let frame = capture.image
        let factor = min(scale, CGFloat(maximumEdge) / max(bounds.width, bounds.height))
        let width = max(1, Int((bounds.width * factor).rounded()))
        let height = max(1, Int((bounds.height * factor).rounded()))
        guard frame.mediaType == "image/png", frame.width > 0, frame.height > 0,
              let source = CGImageSourceCreateWithData(frame.data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == frame.width, image.height == frame.height,
              Self.validateDeliveredSurface(
                  imageWidth: image.width, imageHeight: image.height, bounds: bounds,
                  reportedScale: capture.imageScale.map { ($0.x, $0.y) },
                  requestedWidth: width, requestedHeight: height
              ) else {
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

    private static func run(_ request: Data, timeout: Duration) async throws -> (Data, Int32) {
        try Task.checkCancellation()
        let files = FileManager.default
        guard let executable = Bundle.main.executableURL?.deletingLastPathComponent().appending(path: "NativeDesktopHelper"),
              files.isExecutableFile(atPath: executable.path) else {
            throw Failure(message: "Plaude 缺少原生桌面取景组件。")
        }
        let directory = files.temporaryDirectory.appending(path: "piri-window-capture-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: directory) }

        let requestURL = directory.appending(path: "request")
        let outputURL = directory.appending(path: "response")
        try request.write(to: requestURL, options: .atomic)
        guard files.createFile(atPath: outputURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw Failure(message: "无法建立原生窗口取景通道。")
        }
        let input = try FileHandle(forReadingFrom: requestURL)
        defer { try? input.close() }
        let output = try FileHandle(forUpdating: outputURL)
        defer { try? output.close() }

        let process = Process()
        process.executableURL = executable
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        defer { stop(process) }

        let deadline = ContinuousClock.now + timeout
        while process.isRunning {
            guard ContinuousClock.now < deadline else { throw Failure(message: "原生窗口取景超时。") }
            var information = stat()
            guard fstat(output.fileDescriptor, &information) == 0 else {
                throw Failure(message: "无法读取原生窗口取景进度。")
            }
            guard information.st_size <= Int64(maximumResponseBytes) else {
                throw Failure(message: "原生窗口画面超出大小限制。")
            }
            try await Task.sleep(for: .milliseconds(15))
        }
        try Task.checkCancellation()
        try output.seek(toOffset: 0)
        let data = try output.read(upToCount: Int(maximumResponseBytes) + 1) ?? Data()
        guard data.count <= Int(maximumResponseBytes) else { throw Failure(message: "原生窗口画面超出大小限制。") }
        return (data, process.terminationStatus)
    }

    private static func stop(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        Task.detached {
            try? await Task.sleep(for: .milliseconds(350))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }
}

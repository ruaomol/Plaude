import Foundation
import PiKit

/// Small, asynchronous timing-only journal. No speech, transcript, images,
/// tool arguments or credentials are recorded, and disk work stays off the UI.
final class CallLatencyTrace: @unchecked Sendable {
    static let shared = CallLatencyTrace()
    private let queue = DispatchQueue(label: "local.plaude.call-timing", qos: .utility)
    private let directory: URL
    init(directory: URL = PiRuntime.root.appendingPathComponent("diagnostics")) { self.directory = directory }
    func record(_ event: String, call: String, revision: UInt64, milliseconds: Double? = nil) {
        guard !call.isEmpty else { return }
        let uptime = ProcessInfo.processInfo.systemUptime, wall = Date().timeIntervalSince1970
        queue.async { [directory] in
            var row: [String: Any] = ["event": event, "call": call, "revision": revision, "uptime": uptime, "timestamp": wall]
            if let milliseconds, milliseconds.isFinite { row["milliseconds"] = milliseconds }
            guard var bytes = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]) else { return }; bytes.append(10)
            do {
                let manager = FileManager.default
                try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let file = directory.appendingPathComponent("call-timing.jsonl")
                if let size = (try? manager.attributesOfItem(atPath: file.path)[.size]) as? NSNumber, size.intValue > 2 * 1024 * 1024 {
                    let previous = directory.appendingPathComponent("call-timing.previous.jsonl")
                    try? manager.removeItem(at: previous); try manager.moveItem(at: file, to: previous)
                }
                if !manager.fileExists(atPath: file.path) { manager.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) }
                let handle = try FileHandle(forWritingTo: file); defer { try? handle.close() }
                try handle.seekToEnd(); try handle.write(contentsOf: bytes)
            } catch { /* Timing must never fail a real call. */ }
        }
    }
    func flush() async { await withCheckedContinuation { continuation in queue.async { continuation.resume() } } }
}

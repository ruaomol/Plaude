import Foundation
import PiKit
import Darwin

/// Executes the pinned upstream Python rules, unchanged, in the app-owned runtime.
/// Only events and commands cross this boundary; microphone audio stays native.
final class EidolonPolicy: @unchecked Sendable {
    private final class Deadline: @unchecked Sendable {
        let lock=NSLock()
        var finished=false
        func complete() { lock.lock();finished=true;lock.unlock() }
        func terminateIfPending(_ process:Process) {
            lock.lock();defer { lock.unlock() }
            if !finished,process.isRunning { process.terminate() }
        }
    }
    private let queue = DispatchQueue(label: "local.plaude.eidolon-policy")
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var sequence = 0

    func request(_ event: String, args: [JSON] = [], fields: [String: JSON] = [:]) async throws -> JSON {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                do {
                    if process?.isRunning != true { try launch() }
                    sequence += 1
                    var request = fields
                    request["id"] = .number(Double(sequence)); request["event"] = .string(event)
                    request["args"] = .array(args)
                    var data = try JSONEncoder().encode(JSON.object(request)); data.append(10)
                    guard let input, let output, let process else { throw RPCError("通话服务未就绪") }
                    let deadline = Deadline()
                    DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
                        deadline.terminateIfPending(process)
                    }
                    defer { deadline.complete() }
                    try input.write(contentsOf: data)
                    let line = try readResponse(from: output)
                    let result = try JSONDecoder().decode(JSON.self, from: line)
                    guard result["id"].integer == sequence, result["error"].isNull else { throw RPCError("通话状态同步失败") }
                    continuation.resume(returning: result)
                } catch {
                    close(); continuation.resume(throwing: error)
                }
            }
        }
    }
    private func readResponse(from output: FileHandle) throws -> Data {
        // The worker answers each request with one newline-terminated record.
        // POSIX read returns the bytes currently available in the pipe. It
        // doesn't wait to fill this buffer after a short response.
        var buffer = [UInt8](repeating: 0, count: 4096)
        var line = Data()
        let maximum = 128 * 1024
        while true {
            let count = buffer.withUnsafeMutableBytes { bytes in
                Darwin.read(output.fileDescriptor, bytes.baseAddress, bytes.count)
            }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw RPCError("通话服务已断开") }
            let chunk = buffer.prefix(count)
            if let end = chunk.firstIndex(of: 10) {
                guard end == count - 1, line.count + end <= maximum else { throw RPCError("通话状态同步失败") }
                line.append(contentsOf: chunk[..<end])
                return line
            }
            guard line.count + count <= maximum else { throw RPCError("通话状态同步失败") }
            line.append(contentsOf: chunk)
        }
    }
    private func launch() throws {
        close()
        let process = Process(), stdin = Pipe(), stdout = Pipe()
        try PythonRuntime.configure(process, script: ClawdPerformanceAssets.directory.appendingPathComponent("Eidolon/policy_worker.py"), policy: true)
        process.standardInput = stdin; process.standardOutput = stdout; process.standardError = FileHandle.nullDevice
        try process.run()
        self.process = process; input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading
    }
    private func close() {
        try? input?.close(); try? output?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil; input = nil; output = nil
    }
    func stop() { queue.async { [self] in close() } }
}

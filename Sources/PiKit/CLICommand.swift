import Foundation

public enum CLICommand {
    public static func json(executable: String, profile: String, arguments: [String]) async throws -> JSON {
        try JSONDecoder().decode(JSON.self, from: await output(executable: executable, profile: profile, arguments: arguments))
    }
    public static func jsonLines(executable: String, profile: String, arguments: [String]) async throws -> [JSON] {
        let data = try await output(executable: executable, profile: profile, arguments: arguments)
        return try data.split(separator: 10).filter { !$0.isEmpty }.map { try JSONDecoder().decode(JSON.self, from: Data($0)) }
    }
    public static func output(executable: String, profile: String, arguments: [String], timeout: TimeInterval = 15) async throws -> Data {
        try await Task.detached {
            try PiRuntime.prepareDirectories()
            try PiRuntime.validate(executable: executable)
            let process = Process(), pipe = Pipe()
            let errorURL = PiRuntime.root.appendingPathComponent("tmp/cli-error-\(UUID().uuidString).txt")
            FileManager.default.createFile(atPath: errorURL.path, contents: nil, attributes: [.posixPermissions: 0o600])
            let errorFile = try FileHandle(forWritingTo: errorURL)
            defer { try? errorFile.close(); try? FileManager.default.removeItem(at: errorURL) }
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = (profile == "default" ? [] : ["-p", profile]) + arguments
            process.standardOutput = pipe; process.standardError = errorFile
            process.environment = PiRuntime.environment()
            process.currentDirectoryURL = PiRuntime.workspace
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
            var data = Data()
            while let chunk = try pipe.fileHandleForReading.read(upToCount: 64 * 1024), !chunk.isEmpty {
                guard data.count + chunk.count <= 64 * 1024 * 1024 else { process.terminate(); throw RPCError("Pi CLI response exceeded 64 MB") }
                data.append(chunk)
            }
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let detail = String(data: data.suffix(3000), encoding: .utf8) ?? ""
                let stderr = (try? String(contentsOf: errorURL, encoding: .utf8)) ?? ""
                let message = detail.isEmpty ? String(stderr.suffix(3000)) : detail
                throw RPCError(message.isEmpty ? "Pi CLI 执行失败（\(process.terminationStatus)）" : message)
            }
            return data
        }.value
    }
}

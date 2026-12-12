import Foundation

public struct PiModelConfiguration: Equatable, Sendable {
    public let model: String
    public let provider: String

    public init(model: String, provider: String) {
        self.model = model
        self.provider = provider
    }
    fileprivate init(_ result: JSON) throws {
        guard case .string(let model) = result["model"], case .string(let provider) = result["provider"] else {
            throw RPCError("Pi did not return a valid model configuration")
        }
        self.model = model
        self.provider = provider
    }
}

/// A local control plane for workspace state, Bot rooms, call state and the Pi
/// skill catalog. Pi handles native package and MCP operations.
public enum DesktopBridge {
    public static var resources: URL {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("RuntimeBridge")
        if let packaged, FileManager.default.fileExists(atPath: packaged.appendingPathComponent("pi_bridge.py").path) { return packaged }
        return PlaudeEdition.resourceRoot.appendingPathComponent("Resources/RuntimeBridge")
    }
    @discardableResult
    public static func install(profile: String) async throws -> PiModelConfiguration {
        try PiRuntime.prepareDirectories()
        return PiModelConfiguration(model: "", provider: "pi")
    }
    public static func call(_ operation: String, session: String? = nil, fields: [String: JSON] = [:], timeout: TimeInterval = 15) async throws -> JSON {
        var input = fields
        if operation == "customizations" { input["intent"] = fields["operation"] }
        input["operation"] = .string(operation)
        if let session { input["sessionID"] = .string(session) }
        let data = try JSONEncoder().encode(JSON.object(input))
        let script = resources.appendingPathComponent("pi_bridge.py").path
        // A 5 MiB attachment needs nearly 7 MiB in its base64 JSON envelope.
        let limit = (operation == "bots" && fields["action"]?.string == "attachment" ? 8 : 4) * 1024 * 1024
        return try await Task.detached {
            if !FileManager.default.fileExists(atPath: PiRuntime.root.appendingPathComponent("tmp").path) { try PiRuntime.prepareDirectories() }
            let process = Process(), stdin = Pipe(), stdout = Pipe()
            let log = PiRuntime.root.appendingPathComponent("tmp/desktop-bridge-" + UUID().uuidString)
            FileManager.default.createFile(atPath: log.path, contents: nil, attributes: [.posixPermissions: 0o600])
            defer { try? FileManager.default.removeItem(at: log) }
            let errors = try FileHandle(forWritingTo: log); defer { try? errors.close() }
            try PythonRuntime.configure(process, script: URL(fileURLWithPath: script))
            if operation == "customizations" { process.environment?["PLAUDE_PI_EXECUTABLE"] = PiRuntime.executable }
            process.standardInput = stdin; process.standardOutput = stdout; process.standardError = errors
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
            try stdin.fileHandleForWriting.write(contentsOf: data); try stdin.fileHandleForWriting.close()
            let output = stdout.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
            guard output.count <= limit, let reply = try? JSONDecoder().decode(JSON.self, from: output) else {
                throw RPCError("桌面运行时没有返回有效结果。" + String(decoding: (try? Data(contentsOf: log))?.suffix(2000) ?? Data(), as: UTF8.self))
            }
            guard reply["ok"] == .bool(true), process.terminationStatus == 0 else { throw RPCError(reply["error"].string) }
            return reply["result"]
        }.value
    }
}

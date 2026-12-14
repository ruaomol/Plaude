import Foundation

/// Talks only to the dedicated, signed Cuet bundle shipped inside Plaude.
enum CuetNotificationSender {
    enum Failure: Error { case missing, unsuccessful }
    struct Receipt: Decodable {
        let id: String
        let created: Date
        let fire: Date
    }

    static func call<T: Decodable & Sendable>(_ command: [String], as type: T.Type) async throws -> T {
        let main = Bundle.main
        let helperURL = main.bundleURL.appendingPathComponent("Contents/Helpers/Cuet.app")
        guard main.bundleURL.pathExtension == "app", let identity = main.bundleIdentifier,
              let helper = Bundle(url: helperURL), helper.bundleIdentifier == identity + ".cuet-notifications",
              let executable = helper.executableURL, FileManager.default.isExecutableFile(atPath: executable.path)
        else { throw Failure.missing }
        return try await Task.detached(priority: .userInitiated) {
            let process = Process()
            let pipe = Pipe()
            process.executableURL = executable
            process.arguments = command
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            try process.run()
            let timeout = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + (command.first == "authorize" ? 120 : 8), execute: timeout)
            defer { timeout.cancel() }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0, !data.isEmpty, data.count < 64_000 else { throw Failure.unsuccessful }
            return try JSONDecoder().decode(type, from: data)
        }.value
    }
}

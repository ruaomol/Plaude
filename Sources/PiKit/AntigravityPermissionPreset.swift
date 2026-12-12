import Foundation

public enum AntigravityPermissionPreset: String, CaseIterable, Sendable {
    case requestReview = "request_review"
    case standard = "default"
    case auto
    case turbo

    public static func supportsAuto(_ setup: JSON) -> Bool {
        if let option = modeOption(in: setup) {
            return selectableMode("auto", in: option)
        }
        return setup["modes"]["availableModes"].array.contains { $0["id"] == .string("auto") }
    }

    static func modeOption(in setup: JSON) -> JSON? {
        setup["configOptions"].array.first { $0["id"] == .string("mode") && $0["type"] == .string("select") }
    }

    static func selectableMode(_ id: String, in option: JSON) -> Bool {
        option["options"].array.flatMap { entry in
            entry["value"].isNull ? entry["options"].array : [entry]
        }.contains { $0["value"] == .string(id) }
    }

    var sandboxed: Bool { self == .standard || self == .auto }

    func isolatedSettings(in appDirectory: URL) throws -> URL {
        let toolPermission: String = switch self {
        case .requestReview: "request-review"
        case .standard, .auto: "proceed-in-sandbox"
        case .turbo: "always-proceed"
        }
        // The ACP subcommand reads settings from its CLI directory, while
        // credentials and conversations stay at the shared app-data root.
        // Preserve the user's explicit permission rules and other settings.
        let manager = FileManager.default
        let source = appDirectory.appendingPathComponent("settings.json")
        var settings: [String: JSON] = [:]
        if manager.fileExists(atPath: source.path) {
            guard case .object(let existing) = try JSONDecoder().decode(JSON.self, from: Data(contentsOf: source)) else {
                throw RPCError("Antigravity 设置不是 JSON 对象。")
            }
            settings = existing
        }
        settings["enableTerminalSandbox"] = .bool(sandboxed)
        settings["toolPermission"] = .string(toolPermission)
        settings["allowNonWorkspaceAccess"] = .bool(self == .turbo)
        let directory = appDirectory.appendingPathComponent("plaude-acp-" + UUID().uuidString, isDirectory: true)
        do {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = directory.appendingPathComponent("settings.json")
            try JSONEncoder().encode(JSON.object(settings)).write(to: file, options: .atomic)
            try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            return directory
        } catch {
            try? manager.removeItem(at: directory)
            throw error
        }
    }
}

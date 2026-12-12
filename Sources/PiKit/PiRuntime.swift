import Foundation
import Darwin

/// Runtime paths owned by Plaude. Pi remains the only model/session engine.
/// The app isolates session files and temporary state while honoring the
/// user's Pi provider credentials through the normal Pi configuration API.
public enum PiRuntime {
    private static let appDirectory = PlaudeEdition.isPublic ? "Plaude Community" : "Plaude"
    public static let supportRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support", isDirectory: true)
        .appendingPathComponent(appDirectory, isDirectory: true)
    public static let cacheRoot = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches", isDirectory: true)
        .appendingPathComponent(appDirectory, isDirectory: true)
    public static let root = supportRoot.appendingPathComponent("Runtime", isDirectory: true)
    public static let home = root.appendingPathComponent("pi-home", isDirectory: true)
    public static let userHome = root.appendingPathComponent("user-home", isDirectory: true)
    public static let workspace = supportRoot.appendingPathComponent("Workspaces/Default", isDirectory: true)
    public static let agentDirectory = home.appendingPathComponent("agent", isDirectory: true)
    public static let sessions = root.appendingPathComponent("sessions", isDirectory: true)

    public static var bundledPublicPi: URL {
        if Bundle.main.bundleURL.pathExtension == "app" {
            return Bundle.main.bundleURL.appendingPathComponent("Contents/Resources/PiCLI/bin/pi")
        }
        return PlaudeEdition.resourceRoot.appendingPathComponent(".build/PublicPi/bin/pi")
    }

    private static let publicPiKey = "community.explicitPiPath"
    public static var selectedPublicPi: String? {
        guard PlaudeEdition.isPublic else { return nil }
        let id = PlaudeEdition.publicBundleIdentifier
        guard let path = UserDefaults(suiteName: id)?.persistentDomain(forName: id)?[publicPiKey] as? String,
              path.hasPrefix("/") else { return nil }
        return path
    }

    /// Called only after an explicit selection passes the isolated probe.
    public static func rememberPublicPi(_ path: String?) {
        guard PlaudeEdition.isPublic else { return }
        let defaults = UserDefaults(suiteName: PlaudeEdition.publicBundleIdentifier)
        if let path { defaults?.set(path, forKey: publicPiKey) }
        else { defaults?.removeObject(forKey: publicPiKey) }
    }

    public static func publicPiCandidate(_ selection: URL) throws -> String {
        guard PlaudeEdition.isPublic, selection.isFileURL else { throw RPCError("Select a local Pi executable.") }
        let candidates = isExistingDirectory(selection.path)
            ? ["pi", "bin/pi", "node_modules/.bin/pi"].map { selection.appendingPathComponent($0) } : [selection]
        for url in candidates {
            let resolved = url.resolvingSymlinksInPath()
            if FileManager.default.isExecutableFile(atPath: resolved.path),
               (try? resolved.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true { return url.path }
        }
        throw RPCError("Pi CLI not found. Select the executable or a folder containing pi, bin/pi or node_modules/.bin/pi.")
    }

    /// Synchronous by design; invoke on a background task. Neither a shell
    /// profile nor the caller's HOME, working directory or environment is used.
    public static func checkPublicPi(_ selection: URL, timeout: TimeInterval = 6) throws -> String {
        try probePublicPi(selection, timeout: timeout).path
    }

    public static func probePublicPi(_ selection: URL, timeout: TimeInterval = 6) throws -> (path: String, version: String) {
        let path = try publicPiCandidate(selection)
        try prepareDirectories()
        let proc = Process(), output = Pipe(), done = DispatchSemaphore(value: 0)
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["--version"]
        proc.environment = environment()
        proc.currentDirectoryURL = userHome
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = output
        proc.standardError = FileHandle.nullDevice
        proc.terminationHandler = { _ in done.signal() }
        try proc.run()
        guard done.wait(timeout: .now() + timeout) == .success else {
            if proc.isRunning { proc.terminate() }
            if done.wait(timeout: .now() + 0.25) == .timedOut, proc.isRunning { kill(proc.processIdentifier, SIGKILL) }
            throw RPCError("Pi CLI --version timed out.")
        }
        // Do not wait for EOF from a wrapper's long-lived descendants.
        let fd = output.fileHandleForReading.fileDescriptor
        var bytes = [UInt8](repeating: 0, count: 512)
        guard proc.terminationStatus == 0, fcntl(fd, F_SETFL, O_NONBLOCK) != -1 else {
            throw RPCError("Pi CLI --version failed (\(proc.terminationStatus)). Check the selected file and its dependencies.")
        }
        let count = read(fd, &bytes, 512)
        guard count > 0, count < 512,
              String(decoding: bytes.prefix(count), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                .range(of: #"(?i)^(?:pi\s+)?\d+\.\d+\.\d+(?:[-+][0-9a-z.+-]+)?$"#, options: .regularExpression) != nil else {
            throw RPCError("The selected program did not return a Pi CLI version.")
        }
        return (path, String(decoding: bytes.prefix(count), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Resolve the installed Pi executable without importing a shell profile.
    public static var executable: String {
        let fm = FileManager.default
        if PlaudeEdition.isPublic {
            if let selected = selectedPublicPi { return selected }
            if fm.isExecutableFile(atPath: bundledPublicPi.path) { return bundledPublicPi.path }
            return root.appendingPathComponent("bin/pi").path
        }
        let env = ProcessInfo.processInfo.environment
        let candidates = [
            env["PLAUDE_PI_EXECUTABLE"],
            root.appendingPathComponent("bin/pi").path,
            "/opt/homebrew/bin/pi", "/usr/local/bin/pi", "/usr/bin/pi"
        ].compactMap { $0 }
        if let path = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) { return path }
        if let path = env["PATH"]?.split(separator: ":").map(String.init)
            .map({ URL(fileURLWithPath: $0).appendingPathComponent("pi").path })
            .first(where: { fm.isExecutableFile(atPath: $0) }) { return path }
        return root.appendingPathComponent("bin/pi").path
    }

    public static func prepareDirectories() throws {
        if PlaudeEdition.isPublic {
            // Reject links to another edition before creating or opening state.
            for url in [supportRoot, root, userHome, workspace.deletingLastPathComponent(), workspace,
                        home, agentDirectory, sessions, root.appendingPathComponent("state"),
                        root.appendingPathComponent("config"), root.appendingPathComponent("cache"),
                        root.appendingPathComponent("data"), root.appendingPathComponent("bin"),
                        root.appendingPathComponent("tmp")] + ["models.json", "auth.json", "settings.json", "models-store.json"].map({ agentDirectory.appendingPathComponent($0) }) {
                if (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil {
                    throw RPCError("Public edition requires its own local data directory.")
                }
            }
        }
        for url in [home, userHome, workspace, sessions,
                    root.appendingPathComponent("bin"), root.appendingPathComponent("tmp"),
                    root.appendingPathComponent("cache"), root.appendingPathComponent("config"),
                    root.appendingPathComponent("data"), root.appendingPathComponent("state")] {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
        }
        if PlaudeEdition.isPublic {
            try FileManager.default.createDirectory(at: agentDirectory, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            return
        }
        for name in ["ego-browser", "cua-driver"] {
            let installed = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/" + name)
            let link = root.appendingPathComponent("bin/" + name)
            if FileManager.default.isExecutableFile(atPath: installed.path),
               !FileManager.default.fileExists(atPath: link.path),
               (try? FileManager.default.destinationOfSymbolicLink(atPath: link.path)) == nil {
                try FileManager.default.createSymbolicLink(at: link, withDestinationURL: installed)
            }
        }
    }

    public static func environment(interactive: Bool = false,
                                   inheriting parent: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env: [String: String] = [
            "HOME": userHome.path,
            "PI_CODING_AGENT_DIR": home.appendingPathComponent("agent").path,
            "PI_CODING_AGENT_SESSION_DIR": sessions.path,
            "PATH": root.appendingPathComponent("bin").path + ":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin",
            "XDG_CONFIG_HOME": root.appendingPathComponent("config").path,
            "XDG_DATA_HOME": root.appendingPathComponent("data").path,
            "XDG_STATE_HOME": root.appendingPathComponent("state").path,
            "XDG_CACHE_HOME": root.appendingPathComponent("cache").path,
            "TMPDIR": root.appendingPathComponent("tmp").path + "/",
            "PYTHONNOUSERSITE": "1", "PYTHONUNBUFFERED": "1",
            "SHELL": "/bin/zsh", "LANG": "en_US.UTF-8", "LC_CTYPE": "UTF-8"
        ]
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "NO_PROXY",
                    "http_proxy", "https_proxy", "all_proxy", "no_proxy",
                    "SYSTEMROOT", "__CF_USER_TEXT_ENCODING", "NODE_PATH"] {
            if !PlaudeEdition.isPublic, let value = parent[key] { env[key] = value }
        }
        // Use the app-owned document toolchain when prepared, not a shell
        // profile or a global package installation.
        let tools = root.appendingPathComponent("skill-tools")
        let pythonBin = tools.appendingPathComponent("python/bin")
        let nodeModules = tools.appendingPathComponent("node/node_modules")
        var skillPaths: [String] = []
        if FileManager.default.isExecutableFile(atPath: pythonBin.appendingPathComponent("python3").path) {
            skillPaths.append(pythonBin.path)
        }
        if isExistingDirectory(nodeModules.path) {
            let bin = nodeModules.appendingPathComponent(".bin")
            if isExistingDirectory(bin.path) { skillPaths.append(bin.path) }
            env["NODE_PATH"] = ([nodeModules.path] + [env["NODE_PATH"]].compactMap { $0 }).joined(separator: ":")
        }
        if !skillPaths.isEmpty, let path = env["PATH"] {
            env["PATH"] = (skillPaths + [path]).joined(separator: ":")
        }
        let driver = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/cua-driver")
        if !PlaudeEdition.isPublic, FileManager.default.isExecutableFile(atPath: driver.path) { env["PLAUDE_CUA_DRIVER_CMD"] = driver.path }
        if interactive { env["TERM"] = "xterm-256color" }
        return env
    }

    /// Accept only model IDs explicitly declared in the public profile. This
    /// intentionally excludes upstream presets, auth-only discovery and .env.
    public static func explicitModelIDs(in data: Data) -> Set<String> {
        struct Catalog: Decodable {
            struct Provider: Decodable {
                struct Model: Decodable { let id: String }
                let models: [Model]?
            }
            let providers: [String: Provider]
        }
        guard let catalog = try? JSONDecoder().decode(Catalog.self, from: data) else { return [] }
        var result = Set<String>()
        for (provider, record) in catalog.providers where !provider.isEmpty && !provider.contains(":") && provider != "unknown" {
            for model in record.models ?? [] where !model.id.isEmpty && model.id != "unknown" {
                result.insert(provider + ":" + model.id)
            }
        }
        return result
    }
    public static var explicitModelIDs: Set<String> {
        guard PlaudeEdition.isPublic else { return [] }
        let path = agentDirectory.appendingPathComponent("models.json")
        guard path.resolvingSymlinksInPath().standardizedFileURL.path == path.standardizedFileURL.path,
              let data = try? Data(contentsOf: path) else { return [] }
        return explicitModelIDs(in: data)
    }
    public static let publicModelMessage = "请先选择聊天模型。"
    public static let publicCallMessage = "请先选择通话模型。"
    public static var publicChatSelection: String {
        get {
            guard PlaudeEdition.isPublic else { return "" }
            let id = PlaudeEdition.publicBundleIdentifier
            return UserDefaults(suiteName: id)?.persistentDomain(forName: id)?["community.explicitChatModel"] as? String ?? ""
        }
        set {
            guard PlaudeEdition.isPublic else { return }
            UserDefaults(suiteName: PlaudeEdition.publicBundleIdentifier)?.set(newValue, forKey: "community.explicitChatModel")
        }
    }

    public static func isExistingDirectory(_ path: String) -> Bool {
        var directory: ObjCBool = false
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("/") && FileManager.default.fileExists(atPath: trimmed, isDirectory: &directory) && directory.boolValue
    }
    public static func isInternalWorkspace(_ path: String) -> Bool {
        let canonical = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        let owned = workspace.standardizedFileURL.resolvingSymlinksInPath().path
        return canonical == owned
    }
    public static func isUserProject(_ path: String) -> Bool { isExistingDirectory(path) && !isInternalWorkspace(path) }
    public static func usableWorkspace(_ preferred: String) -> String {
        if isExistingDirectory(preferred) { return preferred }
        try? prepareDirectories()
        return workspace.path
    }
    public static func sessionStartFailure(_ raw: String, workspace: String) -> String? {
        if !isExistingDirectory(workspace) { return "无法开始会话：工作目录不存在（\(workspace)）。请重新选择文件夹后重试。" }
        if raw.localizedCaseInsensitiveContains("pi: command not found") || raw.localizedCaseInsensitiveContains("no such file or directory: pi") {
            return "无法连接 Pi：请安装 @mariozechner/pi-coding-agent，并确保 pi 在 PATH 中。"
        }
        return nil
    }
    public static func validate(executable path: String) throws {
        guard FileManager.default.isExecutableFile(atPath: path) else {
            throw RPCError("未找到 Pi。请先安装 @mariozechner/pi-coding-agent，并确保 pi 在 PATH 中。")
        }
    }
}

import Foundation

/// Finder does not inherit the shell PATH. Probe once, off the main thread,
/// and keep the call policy on a Python which supports PEP 604 unions.
public enum PythonRuntime {
    private static let interpreters: (bridge: URL?, policy: URL?) = {
        let env = ProcessInfo.processInfo.environment
        let paths = [env["PLAUDE_PYTHON_EXECUTABLE"], PiRuntime.root.appendingPathComponent("bin/python3").path,
                     "/opt/homebrew/bin/python3", "/usr/local/bin/python3",
                     "/Library/Frameworks/Python.framework/Versions/Current/bin/python3"].compactMap { $0 }
        var seen = Set<String>(), fallback: URL?
        let search = (env["PATH"] ?? "").split(separator: ":").map { String($0) + "/python3" }
        for path in paths + search + ["/usr/bin/python3"] where path.hasPrefix("/") && seen.insert(path).inserted {
            guard FileManager.default.isExecutableFile(atPath: path) else { continue }
            let test = Process(), url = URL(fileURLWithPath: path)
            test.executableURL = url
            test.arguments = ["-I", "-S", "-c", "import sys, json, dataclasses, zoneinfo; sys.exit(0 if sys.version_info >= (3,10) else 9)"]
            test.environment = PiRuntime.environment()
            test.standardInput = FileHandle.nullDevice
            test.standardOutput = FileHandle.nullDevice
            test.standardError = FileHandle.nullDevice
            do { try test.run() } catch { continue }
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { if test.isRunning { test.terminate() } }
            test.waitUntilExit()
            guard test.terminationReason == .exit else { continue }
            if test.terminationStatus == 0 { return (url, url) }
            if test.terminationStatus == 9 { fallback = url }
        }
        return (fallback, nil)
    }()

    public static func configure(_ process: Process, script: URL, arguments: [String] = [], policy: Bool = false) throws {
        guard FileManager.default.isReadableFile(atPath: script.path) else {
            throw RPCError("应用缺少组件 \(script.lastPathComponent)，请重新安装 Plaude。")
        }
        guard let url = policy ? interpreters.policy : interpreters.bridge else {
            throw RPCError(policy ? "通话需要 Python 3.10 或更高版本。请安装新版 Python 3，或设置 PLAUDE_PYTHON_EXECUTABLE。" :
                                    "未找到 Python 3.9 或更高版本。请检查 Python 安装或设置 PLAUDE_PYTHON_EXECUTABLE。")
        }
        process.executableURL = url
        process.arguments = ["-B", "-s", "-u", script.path] + arguments
        process.environment = PiRuntime.environment()
    }
}

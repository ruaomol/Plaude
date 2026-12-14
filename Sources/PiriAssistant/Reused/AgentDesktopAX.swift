import AppKit
import Darwin
import Foundation

/// Fixed headless commands for the same agent-desktop 1.3.1 AX engine used in Claudex.
@MainActor final class AgentDesktopAX {
    enum Action { case press, setValue(String) }

    enum WindowAction {
        case move(CGPoint)
        case resize(CGSize)
        case minimize
        case restore

        fileprivate var command: String {
            switch self {
            case .move: "move-window"
            case .resize: "resize-window"
            case .minimize: "minimize"
            case .restore: "restore"
            }
        }

        fileprivate var arguments: [String] {
            switch self {
            case .move(let point):
                ["--x=\(point.x)", "--y=\(point.y)"]
            case .resize(let size):
                ["--width", String(Double(size.width)), "--height", String(Double(size.height))]
            case .minimize, .restore:
                []
            }
        }
    }

    struct Window {
        let id: Int
        let pid: pid_t
        let processInstance: String
        let appName: String
        let title: String
        let bounds: CGRect
        let focused: Bool
        let minimized: Bool
        let accessible: Bool
        let visible: Bool
    }

    struct Element: Sendable {
        let role: String
        let label: String
        let value: String?
        let states: [String]
        let bounds: CGRect?
        let pressable: Bool
        let writable: Bool
        fileprivate let reference: String
        fileprivate let namespace: Namespace
    }

    struct Snapshot: Sendable {
        let elements: [Element]
        let context: [String]
        let contentControls: Int
        let scrollAreas: [CGRect]
    }

    struct Delivery: Sendable {
        let ok: Bool
        let text: String
        let disposition: String
    }

    struct Failure: LocalizedError, Sendable {
        let message: String
        let code: String
        var errorDescription: String? { message }

        fileprivate init(_ message: String, code: String) {
            self.message = message
            self.code = code
        }
    }

    // Each input owner gets new native references; no other observation shares
    // this directory, and released elements cannot retain a stale control lease.
    fileprivate final class Namespace: Sendable {
        static let session = "call-observation"
        let directory: URL

        init() throws {
            directory = FileManager.default.temporaryDirectory
                .appending(path: "oregairu-ax-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                     attributes: [.posixPermissions: 0o700])
        }

        deinit { try? FileManager.default.removeItem(at: directory) }
    }

    fileprivate struct Runtime: Sendable {
        let executable: URL
        let helper: URL
    }

    private let runtime: Runtime?

    init() {
        #if arch(arm64)
        let architecture = "arm64"
        #else
        let architecture = "x64"
        #endif
        let folder = [Bundle.main.resourceURL?.appending(path: "RuntimeBridge/AgentDesktop"),
                      Bundle.main.resourceURL?.appending(path: "Resources/AgentDesktop")]
            .compactMap { $0 }
            .map { $0.appending(path: architecture) }
            .first { folder in
                ["agent-desktop", "agent-desktop-macos-helper"].allSatisfy {
                    FileManager.default.isExecutableFile(atPath: folder.appending(path: $0).path)
                }
            }
        runtime = folder.map {
            Runtime(executable: $0.appending(path: "agent-desktop"),
                    helper: $0.appending(path: "agent-desktop-macos-helper"))
        }
    }

    func observe(pid: pid_t, windowID: Int, app: String, windowBounds: CGRect? = nil, includeMenu: Bool = false,
                 valid: @escaping @MainActor () -> Bool) async throws -> Snapshot {
        guard pid > 0, windowID > 0, pid != ProcessInfo.processInfo.processIdentifier else {
            throw Failure("辅助功能观察需要已核实的外部进程和窗口。", code: "scope")
        }
        let namespace = try Namespace()
        let id = "w-\(windowID)"
        let filter = app.isEmpty ? [] : ["--app", app]
        let raw = try await request("snapshot", filter + ["--window-id", id, "--compact", "--include-bounds",
                                                         "--max-depth", "16", "--timeout-ms", "800"],
                                    namespace: namespace, valid: valid)
        let snapshot = try await Task.detached(priority: .userInitiated) {
            try Self.parseSnapshot(raw, namespace: namespace, pid: pid, windowID: id,
                                   windowBounds: windowBounds, app: app)
        }.value
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        if includeMenu && snapshot.contentControls < 8 {
            let menus = await menuElements(pid: pid, app: app, limit: min(45, 100 - snapshot.elements.count), valid: valid)
            try Task.checkCancellation()
            guard valid() else { throw CancellationError() }
            return Snapshot(elements: snapshot.elements + menus, context: snapshot.context, contentControls: snapshot.contentControls, scrollAreas: snapshot.scrollAreas)
        }
        return snapshot
    }

    private func menuElements(pid: pid_t, app: String, limit: Int,
                              valid: @escaping @MainActor () -> Bool) async -> [Element] {
        guard limit > 0, !app.isEmpty, let namespace = try? Namespace(),
              let raw = try? await request("snapshot", ["--app", app, "--surface", "menubar",
                                                         "-i", "--compact", "--include-bounds", "--timeout-ms", "800"],
                                           namespace: namespace, valid: valid) else { return [] }
        return await Task.detached(priority: .userInitiated) {
            (try? Self.parseMenu(raw, namespace: namespace, pid: pid, limit: limit)) ?? []
        }.value
    }

    func perform(_ action: Action, on element: Element,
                 valid: @escaping @MainActor () -> Bool) async throws -> Delivery {
        let command: String
        var args = [element.reference, "--timeout-ms", "1200"]
        let input: Data?
        switch action {
        case .press:
            guard element.pressable else { throw Failure("当前控件不支持语义点击。", code: "action") }
            command = "click"
            input = nil
        case .setValue(let value):
            guard element.writable, value.utf8.count <= 10_000 else {
                throw Failure("当前控件不支持填写，或填写内容过长。", code: "action")
            }
            command = "set-value"
            args.append("--stdin")
            input = Data(value.utf8)
        }
        let reply: (ok: Bool, data: [String: Any]?)
        do {
            let raw = try await request(command, args, input: input, namespace: element.namespace, valid: valid)
            reply = try Self.envelope(raw, command: command)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as Failure where error.code == "runtime" || error.code == "prepare" {
            throw error
        } catch {
            // Once the engine starts, a broken or missing envelope does not
            // establish that the external app received no input.
            return Delivery(ok: false, text: "未收到可核对的辅助功能回执。请先观察窗口，避免重复发送可能已经执行的操作。",
                            disposition: "unknown")
        }
        let data = reply.data
        let disposition = data?["disposition"] as? [String: Any]
        let delivery = disposition?["delivery"] as? String ?? "unknown"
        let retry = disposition?["retry"] as? String
        if reply.ok, ["delivered", "delivered_verified", "delivered_unverified"].contains(delivery) {
            let text = delivery == "delivered_verified"
                ? "辅助功能操作已送达，并核对了控件状态。"
                : "辅助功能操作已送达。先重新观察外部应用状态，再决定下一步。"
            return Delivery(ok: true, text: text, disposition: delivery)
        }
        let issue = (data?["message"] as? String).map { String($0.prefix(350)) } ?? "原生辅助功能未确认操作结果。"
        let guidance = delivery == "not_delivered" && retry != "unsafe"
            ? "请重新观察当前窗口。"
            : "操作可能已经部分送达。请先观察实际状态，避免重复操作。"
        return Delivery(ok: false, text: issue + " " + guidance, disposition: retry == "unsafe" ? "unknown" : delivery)
    }

    func windows(app: String?, valid: @escaping @MainActor () -> Bool) async throws -> [Window] {
        let args = ["--timeout-ms", "1800"] + (app.map { ["--app", $0] } ?? [])
        let raw = try await request("list-windows", args, namespace: Namespace(), valid: valid)
        guard let reply = try JSONSerialization.jsonObject(with: raw) as? [String: Any],
              reply["version"] as? String == "2.6", reply["command"] as? String == "list-windows",
              reply["ok"] as? Bool == true, let rows = reply["data"] as? [[String: Any]] else {
            throw Failure("辅助功能引擎未返回窗口清单。", code: "window_inventory")
        }
        return rows.compactMap { row in
            guard let key = row["id"] as? String, key.hasPrefix("w-"), let id = Int(key.dropFirst(2)),
                  let rawPID = row["pid"] as? Int, let pid = pid_t(exactly: rawPID), pid > 0,
                  let instance = row["process_instance"] as? String,
                  let bounds = Self.bounds(row["bounds"]) else { return nil }
            return Window(id: id, pid: pid, processInstance: instance, appName: row["app_name"] as? String ?? "",
                          title: row["title"] as? String ?? "", bounds: bounds, focused: row["is_focused"] as? Bool == true,
                          minimized: row["minimized"] as? Bool == true, accessible: row["accessible"] as? Bool == true,
                          visible: row["visible"] as? Bool == true)
        }
    }

    func perform(_ action: WindowAction, on window: Window, app: String,
                 valid: @escaping @MainActor () -> Bool) async throws {
        let id = "w-\(window.id)"
        let raw = try await request(action.command, ["--app", app, "--window-id", id] + action.arguments,
                                    namespace: Namespace(), valid: valid)
        let reply = try Self.envelope(raw, command: action.command)
        guard reply.ok, let target = reply.data?["target"] as? [String: Any],
              target["id"] as? String == id, let process = target["process"] as? [String: Any],
              process["pid"] as? Int == Int(window.pid), process["instance"] as? String == window.processInstance,
              let disposition = reply.data?["disposition"] as? [String: Any],
              disposition["delivery"] as? String == "delivered_verified" else {
            throw Failure("原生辅助功能引擎未确认窗口几何操作。", code: "window_geometry")
        }
    }

    private func request(_ command: String, _ arguments: [String], input: Data? = nil, namespace: Namespace,
                         valid: @escaping @MainActor () -> Bool) async throws -> Data {
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        guard let runtime else { throw Failure("应用缺少随包提供的原生辅助功能引擎。", code: "runtime") }
        let job = Job(runtime: runtime, namespace: namespace, arguments: [command] + arguments, input: input)
        let monitor = Task { @MainActor in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(35)) } catch { return }
                if !valid() { job.cancel(); return }
            }
        }
        defer { monitor.cancel() }
        let raw = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do { continuation.resume(returning: try job.run()) }
                    catch { continuation.resume(throwing: error) }
                }
            }
        } onCancel: {
            job.cancel()
        }
        try Task.checkCancellation()
        guard valid() else { throw CancellationError() }
        return raw
    }

    private nonisolated static func envelope(_ raw: Data, command: String) throws -> (ok: Bool, data: [String: Any]?) {
        guard let reply = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              reply["version"] as? String == "2.6", reply["command"] as? String == command,
              let ok = reply["ok"] as? Bool else {
            throw Failure("辅助功能引擎没有返回有效回执。请重新观察，避免重复可能已投递的操作。", code: "protocol")
        }
        return (ok, reply[ok ? "data" : "error"] as? [String: Any])
    }

    private nonisolated static func parseSnapshot(
        _ raw: Data, namespace: Namespace, pid: pid_t, windowID: String, windowBounds: CGRect?, app: String
    ) throws -> Snapshot {
        let response = try envelope(raw, command: "snapshot")
        guard response.ok, let data = response.data else {
            let message = response.data?["message"] as? String ?? "辅助功能引擎未能观察窗口。"
            throw Failure(message, code: response.data?["code"] as? String ?? "observe")
        }
        let window = data["window"] as? [String: Any]
        guard (window?["id"] as? String ?? data["window_id"] as? String) == windowID,
              let tree = data["tree"] as? [String: Any],
              let snapshotID = data["snapshot_id"] as? String,
              snapshotID.range(of: #"^s[a-z0-9]{1,32}$"#, options: .regularExpression) != nil else {
            throw Failure("辅助功能观察与目标窗口身份不一致（\(app)）。", code: "scope")
        }
        let refMap = data["ref_count"] as? Int == 0 ? [:] : try references(for: snapshotID, namespace: namespace)
        let actualBounds = windowBounds ?? bounds(tree["bounds"])
        let staticText = Set(["statictext", "text"])
        let generic = Set(["group", "generic", "container"])
        let chrome = Set(["window", "closebutton", "minimizebutton", "zoombutton", "toolbar", "titlebar"])
        var elements: [Element] = []
        var context: [String] = []
        var contentControls = 0
        var scrollAreas: [CGRect] = []
        let scrollRoles: Set<String> = ["scrollarea", "scrollview", "webarea", "table", "outline", "list", "textarea"]

        func labelText(_ node: [String: Any]) -> String {
            let name = node["name"] as? String ?? ""
            let value = nativeValue(node["value"]) ?? ""
            return String((name.isEmpty ? value : name).prefix(220))
                .replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func children(_ node: [String: Any]) -> [[String: Any]] {
            node["children"] as? [[String: Any]] ?? []
        }

        func visible(_ node: [String: Any]) -> Bool {
            guard let rect = bounds(node["bounds"]), rect.width > 0, rect.height > 0,
                  !(node["states"] as? [String] ?? []).contains("offscreen") else { return false }
            return actualBounds.map { $0.intersects(rect) } ?? true
        }

        func ownLabel(_ node: [String: Any]) -> String {
            let label = labelText(node)
            if !label.isEmpty { return label }
            var words: [String] = []
            func collect(_ child: [String: Any]) {
                guard words.count < 5, child["ref_id"] == nil, visible(child) else { return }
                if staticText.contains(child["role"] as? String ?? "") {
                    let text = labelText(child)
                    if !text.isEmpty && !words.contains(text) { words.append(text) }
                } else {
                    for nested in children(child) { collect(nested) }
                }
            }
            for child in children(node) { collect(child) }
            return words.count <= 4 ? words.joined(separator: " ") : ""
        }

        func visit(_ node: [String: Any], amongChrome: Bool = false) {
            let role = node["role"] as? String ?? ""
            // Containers frequently have no actionable ref. Keep geometry
            // separately so targeting never renumbers the visible controls.
            if !amongChrome, scrollRoles.contains(role), visible(node), let box = bounds(node["bounds"]) {
                scrollAreas.append(box)
            }
            let frameRole = chrome.contains(role) && role != "window"
            if staticText.contains(role), visible(node), context.count < 24 {
                let line = labelText(node)
                if !line.isEmpty && !context.contains(line) { context.append(line) }
            }
            if elements.count < 100, visible(node), let ref = node["ref_id"] as? String,
               let entry = refEntry(ref, snapshotID: snapshotID, refMap: refMap),
               entry["pid"] as? Int == Int(pid), entry["source_window_id"] as? String == windowID {
                let label = ownLabel(node)
                let states = node["states"] as? [String] ?? []
                let actions = node["available_actions"] as? [String] ?? []
                let pressable = actions.contains("Click") && !states.contains("disabled")
                let writable = actions.contains("SetValue") && !states.contains("disabled")
                if (!label.isEmpty || !generic.contains(role)) && (!label.isEmpty || pressable || writable) {
                    elements.append(Element(role: role, label: label, value: nativeValue(node["value"]),
                                            states: states, bounds: bounds(node["bounds"]),
                                            pressable: pressable, writable: writable, reference: ref, namespace: namespace))
                    if !amongChrome && !frameRole && (pressable || writable) { contentControls += 1 }
                }
            }
            for child in children(node) { visit(child, amongChrome: amongChrome || frameRole) }
        }

        visit(tree)
        return Snapshot(elements: elements, context: context, contentControls: contentControls, scrollAreas: scrollAreas)
    }

    /// As in Claudex, interleave app menu branches so system Edit/Window
    /// commands cannot crowd out the app's own controls in a sparse window.
    private nonisolated static func parseMenu(_ raw: Data, namespace: Namespace, pid: pid_t, limit: Int) throws -> [Element] {
        let response = try envelope(raw, command: "snapshot")
        guard response.ok, let data = response.data,
              let tree = data["tree"] as? [String: Any],
              let roots = tree["children"] as? [[String: Any]],
              let snapshotID = data["snapshot_id"] as? String,
              snapshotID.range(of: #"^s[a-z0-9]{1,32}$"#, options: .regularExpression) != nil else { return [] }
        let refMap = try references(for: snapshotID, namespace: namespace)
        let branches: [[Element]] = roots.dropFirst().map { root in
            var elements: [Element] = []
            func collect(_ node: [String: Any], path: [String]) {
                guard elements.count < limit else { return }
                let label = (node["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let path = label.isEmpty || path.last == label ? path : path + [label]
                let children = node["children"] as? [[String: Any]] ?? []
                if children.isEmpty, !label.isEmpty,
                   let ref = node["ref_id"] as? String,
                   let entry = refEntry(ref, snapshotID: snapshotID, refMap: refMap),
                   entry["pid"] as? Int == Int(pid),
                   (node["available_actions"] as? [String] ?? []).contains("Click") {
                    let states = node["states"] as? [String] ?? []
                    if !states.contains("disabled") {
                        elements.append(Element(role: "menuitem", label: String(path.joined(separator: " › ").prefix(240)),
                                                value: nil, states: states, bounds: nil, pressable: true,
                                                writable: false, reference: ref, namespace: namespace))
                    }
                }
                for child in children { collect(child, path: path) }
            }
            collect(root, path: [])
            return elements
        }
        var elements: [Element] = []
        for index in 0..<limit {
            for branch in branches where branch.indices.contains(index) {
                elements.append(branch[index])
                if elements.count == limit { return elements }
            }
        }
        return elements
    }

    private nonisolated static func bounds(_ any: Any?) -> CGRect? {
        guard let box = any as? [String: Any],
              let x = box["x"] as? Double, let y = box["y"] as? Double,
              let width = box["width"] as? Double, let height = box["height"] as? Double,
              [x, y, width, height].allSatisfy(\.isFinite), width >= 0, height >= 0 else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private nonisolated static func nativeValue(_ any: Any?) -> String? {
        if let text = any as? String { return String(text.prefix(300)) }
        return (any as? NSNumber)?.stringValue
    }

    private nonisolated static func references(for snapshot: String, namespace: Namespace) throws -> [String: Any] {
        let path = namespace.directory.appending(path: "sessions/\(Namespace.session)/snapshots/\(snapshot)/refmap.json")
        let values = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? .max) <= 16_000_000,
              let stored = try? JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any],
              let inner = stored["inner"] as? [String: Any] else {
            throw Failure("无法核对当前窗口的原生控件归属。", code: "refs")
        }
        return inner
    }

    private nonisolated static func refEntry(
        _ ref: String, snapshotID: String, refMap: [String: Any]
    ) -> [String: Any]? {
        let prefix = "@\(snapshotID):e"
        guard ref.hasPrefix(prefix) else { return nil }
        let index = ref.dropFirst(prefix.count)
        guard index.range(of: #"^[1-9][0-9]*$"#, options: .regularExpression) != nil else { return nil }
        return refMap["@e" + index] as? [String: Any]
    }
}

private extension AgentDesktopAX {
    /// Spawn a fresh process group so withdrawing a PI turn terminates both
    /// the original CLI and any native helper it owns.
    final class Job: @unchecked Sendable {
        private let runtime: Runtime
        private let namespace: Namespace
        private let arguments: [String]
        private let input: Data?
        private let lock = NSLock()
        private var stopped = false
        private var child: pid_t = 0

        init(runtime: Runtime, namespace: Namespace, arguments: [String], input: Data?) {
            self.runtime = runtime
            self.namespace = namespace
            self.arguments = arguments
            self.input = input
        }

        func cancel() {
            lock.lock()
            stopped = true
            if child > 0 { kill(-child, SIGTERM) }
            lock.unlock()
        }

        func run() throws -> Data {
            let resultURL = namespace.directory.appending(path: UUID().uuidString)
            guard FileManager.default.createFile(atPath: resultURL.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw Failure("无法打开辅助功能回执文件。", code: "prepare")
            }
            defer { try? FileManager.default.removeItem(at: resultURL) }
            guard let output = try? FileHandle(forUpdating: resultURL) else {
                throw Failure("无法打开辅助功能回执文件。", code: "prepare")
            }
            defer { try? output.close() }
            let pipe = input.map { _ in Pipe() }
            let reader = pipe?.fileHandleForReading
            let writer = pipe?.fileHandleForWriting
            let null = Darwin.open("/dev/null", O_RDWR | O_CLOEXEC)
            guard null >= 0 else { throw Failure("无法打开辅助功能进程通道。", code: "prepare") }
            defer { Darwin.close(null) }
            if let writer, fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) == -1 {
                throw Failure("无法打开辅助功能文本通道。", code: "prepare")
            }

            let pid = try spawn(output: output.fileDescriptor, stdin: reader?.fileDescriptor ?? null,
                                stderr: null, closeInChild: writer?.fileDescriptor)
            try? reader?.close()
            if let input, let writer {
                try? writer.write(contentsOf: input)
                try? writer.close()
            }
            var settled = false
            defer {
                if !settled || isStopped { stopAndReap(pid) }
                lock.lock()
                child = 0
                lock.unlock()
            }
            let deadline = ProcessInfo.processInfo.systemUptime + 3.5
            var status: Int32 = 0
            while true {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid { settled = true; break }
                if result == -1 && errno != EINTR { break }
                if isStopped { throw CancellationError() }
                var info = stat()
                if ProcessInfo.processInfo.systemUptime >= deadline ||
                    (fstat(output.fileDescriptor, &info) == 0 && info.st_size > 4_000_000) {
                    throw Failure("辅助功能执行超过时限或输出过大。请重新观察，避免重复可能已投递的操作。", code: "timeout")
                }
                usleep(15_000)
            }
            if isStopped { throw CancellationError() }
            try output.seek(toOffset: 0)
            let raw = try output.read(upToCount: 4_000_001) ?? Data()
            guard !raw.isEmpty, raw.count <= 4_000_000 else {
                throw Failure("辅助功能引擎没有可核对的回执。请重新观察后再操作。", code: "transport")
            }
            return raw
        }

        private var isStopped: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }

        private func spawn(output: Int32, stdin: Int32, stderr: Int32, closeInChild: Int32?) throws -> pid_t {
            var attributes: posix_spawnattr_t?
            var actions: posix_spawn_file_actions_t?
            guard posix_spawnattr_init(&attributes) == 0 else {
                throw Failure("无法初始化辅助功能进程。", code: "prepare")
            }
            defer { posix_spawnattr_destroy(&attributes) }
            guard posix_spawn_file_actions_init(&actions) == 0 else {
                throw Failure("无法初始化辅助功能进程通道。", code: "prepare")
            }
            defer { posix_spawn_file_actions_destroy(&actions) }
            guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
                  posix_spawnattr_setpgroup(&attributes, 0) == 0,
                  posix_spawn_file_actions_adddup2(&actions, stdin, STDIN_FILENO) == 0,
                  posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO) == 0,
                  posix_spawn_file_actions_adddup2(&actions, stderr, STDERR_FILENO) == 0,
                  closeInChild.map({ posix_spawn_file_actions_addclose(&actions, $0) == 0 }) ?? true else {
                throw Failure("无法隔离辅助功能进程。", code: "prepare")
            }
            let executable = runtime.executable.path
            let argv = [executable, "--session", Namespace.session] + arguments
            var environment = ProcessInfo.processInfo.environment.filter {
                !$0.key.hasPrefix("AGENT_DESKTOP_") && !$0.key.hasPrefix("DYLD_")
            }
            environment["AGENT_DESKTOP_HOME"] = namespace.directory.path
            environment["AGENT_DESKTOP_MACOS_HELPER_PATH"] = runtime.helper.path
            let env = environment.map { $0.key + "=" + $0.value }
            var argPointers = argv.map { strdup($0) } + [nil]
            var envPointers = env.map { strdup($0) } + [nil]
            defer {
                argPointers.forEach { free($0) }
                envPointers.forEach { free($0) }
            }
            lock.lock()
            defer { lock.unlock() }
            guard !stopped else { throw CancellationError() }
            let code = argPointers.withUnsafeMutableBufferPointer { argv in
                envPointers.withUnsafeMutableBufferPointer { env in
                    posix_spawn(&child, executable, &actions, &attributes, argv.baseAddress!, env.baseAddress!)
                }
            }
            guard code == 0 else {
                child = 0
                throw Failure("无法启动随包的辅助功能引擎（\(code)）。", code: "runtime")
            }
            return child
        }

        private func stopAndReap(_ pid: pid_t) {
            kill(-pid, SIGTERM)
            let deadline = ProcessInfo.processInfo.systemUptime + 0.18
            var status: Int32 = 0
            while ProcessInfo.processInfo.systemUptime < deadline {
                let result = waitpid(pid, &status, WNOHANG)
                if result == pid || (result == -1 && errno == ECHILD) { break }
                usleep(10_000)
            }
            kill(-pid, SIGKILL)
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        }
    }
}

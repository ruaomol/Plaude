import SwiftUI
import AppKit
import Darwin
import PiKit

@MainActor final class CodeShellPool {
    private var sessions: [String: CodeShellSession] = [:]
    func session(_ root: String) -> CodeShellSession {
        if let session = sessions[root] { return session }
        let session = CodeShellSession(root: root); sessions[root] = session; return session
    }
    func stop() { sessions.values.forEach { $0.stop() }; sessions = [:] }
}
@MainActor final class CodeShellSession: ObservableObject {
    struct Chunk { let sequence: Int; let data: String }
    let root: String
    @Published private(set) var output: [Chunk] = []
    @Published private(set) var error: String?
    private var process: Process?, master: FileHandle?, reader: DispatchSourceRead?
    private var sequence = 0, byteCount = 0
    private var generation = UUID()
    init(root: String) { self.root = root }
    func start() {
        guard process == nil else { return }
        var masterFD: Int32 = -1, slaveFD: Int32 = -1
        var dimensions = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &dimensions) == 0 else { error = "无法创建本地终端。"; return }
        let master = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true), slave = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        let task = Process(), token = UUID(); generation = token
        task.executableURL = URL(fileURLWithPath: "/usr/bin/script"); task.arguments = ["-q", "/dev/null", "/bin/zsh", "-i"]
        task.currentDirectoryURL = URL(fileURLWithPath: root)
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"; environment["COLORTERM"] = "truecolor"; environment["LANG"] = "en_US.UTF-8"
        task.environment = environment; task.standardInput = slave; task.standardOutput = slave; task.standardError = slave
        let reader = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: .global(qos: .userInitiated))
        reader.setEventHandler { [weak self] in
            var bytes = [UInt8](repeating: 0, count: 16384)
            let count = Darwin.read(masterFD, &bytes, bytes.count)
            guard count > 0 else { return }
            let data = Data(bytes.prefix(count))
            Task { @MainActor [weak self] in
                guard let self, generation == token else { return }
                sequence += 1; byteCount += data.count
                output.append(Chunk(sequence: sequence, data: data.base64EncodedString()))
                while byteCount > 1024 * 1024, output.count > 1 { byteCount -= (Data(base64Encoded: output.removeFirst().data)?.count ?? 0) }
            }
        }
        task.terminationHandler = { [weak self] task in
            Task { @MainActor [weak self] in
                guard let self, generation == token else { return }
                reader.cancel(); error = "终端已退出（\(task.terminationStatus)）。"
            }
        }
        do { try task.run(); try slave.close(); self.process = task; self.master = master; self.reader = reader; reader.resume() }
        catch { reader.cancel(); reader.resume(); try? slave.close(); try? master.close(); self.error = error.localizedDescription }
    }
    func send(_ value: String) { guard value.utf8.count < 1024 * 1024 else { return }; try? master?.write(contentsOf: Data(value.utf8)) }
    func resize(_ value: String) {
        guard let data = value.data(using: .utf8), let size = try? JSONSerialization.jsonObject(with: data) as? [String: Int], let descriptor = master?.fileDescriptor else { return }
        var dimensions = winsize(ws_row: UInt16(clamping: min(500, max(2, size["rows"] ?? 24))), ws_col: UInt16(clamping: min(500, max(10, size["cols"] ?? 80))), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(descriptor, TIOCSWINSZ, &dimensions)
    }
    func stop() { generation = UUID(); reader?.cancel(); reader = nil; if process?.isRunning == true { process?.terminate() }; process = nil; try? master?.close(); master = nil }
}
struct CodeShellPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var session: CodeShellSession
    var detached = false
    var body: some View {
        CodePanelWebSurface(snapshot: ["scene": "terminal", "workspaceRoot": session.root, "locale": store.interfaceLocale, "failure": session.error ?? "", "expanded": store.codeExpandedPane == "terminal", "detached": detached, "output": session.output.map { ["sequence": $0.sequence, "data": $0.data] as [String: Any] }]) { action, value in
            switch action {
            case "shellInput": session.send(value)
            case "shellResize": session.resize(value)
            case "shellLink": if let url = URL(string: value), ["https", "http"].contains(url.scheme) { NSWorkspace.shared.open(url) }
            case "close": if detached { CodePanelWindowController.shared.close("terminal", workspace: session.root) } else { store.showCodeTerminal = false }
            case "detach": CodePanelWindowController.shared.openTerminal(store: store)
            case "expand": store.codeExpandedPane = store.codeExpandedPane == "terminal" ? nil : "terminal"
            case "refresh": session.stop(); session.start()
            case "folder": NSWorkspace.shared.open(URL(fileURLWithPath: session.root))
            case "error": store.error = "Code 终端：" + value
            default: break
            }
        }.task { session.start() }
    }
}

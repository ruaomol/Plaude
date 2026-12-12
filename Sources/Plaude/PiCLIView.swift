import AppKit
import SwiftUI
import PiKit
import Darwin

@MainActor final class PiTerminal: ObservableObject {
    @Published var screen = TerminalScreen()
    @Published var running = false
    @Published var exitStatus: Int32?
    @Published var error: String?
    private var process: Process?
    private var master: FileHandle?
    private var reader: DispatchSourceRead?
    private var generation = UUID()

    func start(executable: String, profile: String, cwd: String, arguments: [String] = ["model"]) {
        guard !running else { return }
        do { try PiRuntime.prepareDirectories(); try PiRuntime.validate(executable: executable) }
        catch { self.error = error.localizedDescription; return }
        var masterFD: Int32 = -1, slaveFD: Int32 = -1
        var size = winsize(ws_row: UInt16(screen.rows), ws_col: UInt16(screen.columns), ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &size) == 0 else { error = "Could not create a native PTY"; return }
        let output = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        let slave = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: true)
        let proc = Process(); let token = UUID(); generation = token
        proc.executableURL = URL(fileURLWithPath: executable)
        proc.arguments = (profile == "default" ? [] : ["-p", profile]) + arguments
        proc.currentDirectoryURL = PiRuntime.workspace
        proc.environment = PiRuntime.environment(interactive: true); proc.standardInput = slave; proc.standardOutput = slave; proc.standardError = slave
        let source = DispatchSource.makeReadSource(fileDescriptor: masterFD, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self] in
            // FileHandle.read(upToCount:) can wait for the full count on a PTY.
            // Read the currently available bytes once, so short interactive prompts render immediately.
            var bytes = [UInt8](repeating: 0, count: 16384)
            let count = Darwin.read(output.fileDescriptor, &bytes, bytes.count)
            guard count > 0 else {
                DispatchQueue.main.async { [weak self] in if self?.generation == token { self?.reader?.cancel() } }
                return
            }
            let data = Data(bytes.prefix(count))
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }; self.screen.consume(data)
            }
        }
        proc.terminationHandler = { [weak self] p in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.running = false; self.exitStatus = p.terminationStatus
            }
        }
        do { try proc.run(); try slave.close(); master = output; reader = source; process = proc; running = true; source.resume() }
        catch { source.cancel(); source.resume(); self.error = error.localizedDescription; try? output.close(); try? slave.close() }
    }
    func send(_ text: String) { if let data = text.data(using: .utf8) { try? master?.write(contentsOf: data) } }
    func interrupt() { process?.interrupt() }
    func stop() {
        generation = UUID(); reader?.cancel(); reader = nil
        if let process, process.isRunning {
            process.terminate()
            DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if process.isRunning { kill(process.processIdentifier, SIGKILL) } }
        }
        try? master?.close(); master = nil; running = false
    }
}

struct PiCLIView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) var dismiss
    @StateObject private var terminal = PiTerminal()
    var arguments = ["model"]
    var title = "Choose your model"
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(title).font(Theme.sans(20, weight: .medium))
                    Text("Independent Pi CLI · ↑ ↓ to navigate, Return to select, Esc to go back")
                        .font(Theme.sans( 11)).foregroundStyle(Theme.secondary)
                }
                Spacer()
                IconButton(icon: "xmark", label: "关闭 Pi CLI") { terminal.stop(); dismiss() }
            }
            NativeTerminalView(screen: terminal.screen.text, onInput: terminal.send, onInterrupt: terminal.interrupt)
                .frame(height: 435).background(Theme.sidebar, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 0.7))
            if let error = terminal.error { Text(error).font(Theme.sans( 12)).foregroundStyle(Theme.clay) }
            HStack {
                Text(terminal.running ? "pi " + arguments.joined(separator: " ") : "Pi exited with status \(terminal.exitStatus.map(String.init) ?? "—").")
                    .font(Theme.sans( 10)).foregroundStyle(Theme.secondary)
                Spacer()
                Button(terminal.running ? "Cancel" : "Done") {
                    terminal.stop(); dismiss()
                }.buttonStyle(.borderedProminent).tint(Theme.clay)
            }
        }.padding(24).frame(width: 850).background(Theme.canvas).foregroundStyle(Theme.text)
            .interactiveDismissDisabled(terminal.running)
            .onAppear { terminal.start(executable: store.executable, profile: store.profile, cwd: store.workspace, arguments: arguments) }
            .onDisappear { terminal.stop() }
    }
}

struct NativeTerminalView: NSViewRepresentable {
    var screen: String
    var onInput: (String) -> Void
    var onInterrupt: () -> Void
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(), text = TerminalTextView()
        text.isEditable = false; text.isSelectable = true; text.drawsBackground = false
        text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        text.textColor = NSColor(Theme.text); text.textContainerInset = NSSize(width: 12, height: 12)
        text.isHorizontallyResizable = true; text.textContainer?.widthTracksTextView = false
        text.textContainer?.containerSize = NSSize(width: 10000, height: 10000)
        text.autoresizingMask = [.width]; text.onInput = onInput; text.onInterrupt = onInterrupt
        text.setAccessibilityLabel("Pi CLI terminal"); text.setAccessibilityIdentifier("pi-cli-terminal")
        scroll.documentView = text; scroll.hasVerticalScroller = true; scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.drawsBackground = false
        DispatchQueue.main.async { text.window?.makeFirstResponder(text) }
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? TerminalTextView else { return }
        if text.string != screen { text.string = screen }
        text.onInput = onInput; text.onInterrupt = onInterrupt
        text.textColor = NSColor(Theme.text)
    }
    final class TerminalTextView: NSTextView {
        var onInput: ((String) -> Void)?
        var onInterrupt: (() -> Void)?
        override var acceptsFirstResponder: Bool { true }
        override func keyDown(with event: NSEvent) {
            if event.modifierFlags.contains(.command) {
                if event.charactersIgnoringModifiers == "v", let text = NSPasteboard.general.string(forType: .string) { onInput?(text) }
                else { super.keyDown(with: event) }
                return
            }
            if event.modifierFlags.contains(.control), let scalar = event.charactersIgnoringModifiers?.lowercased().unicodeScalars.first {
                if scalar.value == 99 { onInterrupt?() }
                else if let control = UnicodeScalar(scalar.value & 0x1f) { onInput?(String(control)) }
                return
            }
            let special: [UInt16: String] = [123: "\u{1b}[D", 124: "\u{1b}[C", 125: "\u{1b}[B", 126: "\u{1b}[A", 36: "\r", 76: "\r", 53: "\u{1b}", 51: "\u{7f}", 48: "\t", 116: "\u{1b}[5~", 121: "\u{1b}[6~"]
            onInput?(special[event.keyCode] ?? event.characters ?? "")
        }
    }
}

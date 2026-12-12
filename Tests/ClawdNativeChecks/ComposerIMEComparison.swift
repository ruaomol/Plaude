import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class Trace: NSObject, NSTextViewDelegate {
    let target: NativeComposer.Coordinator
    let model: () -> String
    var events: [[String: Any]] = []
    init(_ target: NativeComposer.Coordinator, model: @escaping () -> String) { self.target = target; self.model = model }
    func textView(_ view: NSTextView, shouldChangeTextIn range: NSRange, replacementString: String?) -> Bool {
        events.append(["event": "shouldChange", "editor": view.string, "model": model(), "marked": view.hasMarkedText(), "range": NSStringFromRange(range), "replacement": replacementString ?? "<nil>"])
        return target.textView(view, shouldChangeTextIn: range, replacementString: replacementString)
    }
    func textDidChange(_ notification: Notification) {
        let view = notification.object as! NSTextView
        let before = model()
        target.textDidChange(notification)
        events.append(["event": "didChange", "editor": view.string, "modelBefore": before, "modelAfter": model(), "marked": view.hasMarkedText()])
    }
}

@main struct ComposerIMEComparison {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let suite = "ime-compare-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let folder = URL(fileURLWithPath: "Artifacts/bot-ime-20261117")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent(suite + ".json"))
        let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"
        store.isConnected = true
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder.appendingPathComponent(suite + ".json")) }
        let window = NSWindow(contentRect: .init(x: 80, y: 80, width: 700, height: 240), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; defer { window.orderOut(nil) }
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func settle() async throws { try await Task.sleep(for: .milliseconds(80)) }
        var records: [[String: Any]] = []
        for mode in [WorkspaceMode.chat, .code, .bot] {
            store.newConversation(mode); store.draft = ""; store.botSetup.goal = ""
            if mode == .bot { store.prepareBotHome(); window.contentView = NSHostingView(rootView: BotHomeComposer(focused: .constant(false)).environmentObject(store)) }
            else if mode == .code { window.contentView = NSHostingView(rootView: CodeComposerView(home: true, branch: "").environmentObject(store).environmentObject(prefs)) }
            else { window.contentView = NSHostingView(rootView: ComposerView().environmentObject(store).environmentObject(prefs)) }
            window.makeKeyAndOrderFront(nil); try await settle()
            let editor = all(window.contentView!).compactMap { $0 as? ComposerTextView }.first!
            window.makeFirstResponder(editor)
            let trace = Trace(editor.delegate as! NativeComposer.Coordinator, model: { mode == .bot ? store.botSetup.goal : store.draft })
            editor.delegate = trace
            func record(_ phase: String) { records.append(["mode": mode.rawValue, "phase": phase, "editor": editor.string, "draft": mode == .bot ? store.botSetup.goal : store.draft, "marked": editor.hasMarkedText()]) }
            editor.setMarkedText("n", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: NSNotFound, length: 0)); record("n")
            editor.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: .init(location: NSNotFound, length: 0)); record("ni")
            editor.insertText("你", replacementRange: editor.markedRange()); editor.unmarkText(); record("commit-before-redraw")
            try await settle(); record("commit-after-redraw")
            records.append(["mode": mode.rawValue, "nativeCallbacks": trace.events])
            editor.delegate = trace.target

        }
        try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("comparison.json"))
        print(records)
    }
}

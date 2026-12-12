import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct BotComposerIMEChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        NSApp.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: "Artifacts/bot-ime-20261117", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.bot-ime." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = output.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        store.botTransport = { _ in .object(["bots": .array([]), "rooms": .array([])]) }
        store.isConnected = true; store.switchMode(.bot); store.prepareBotHome()
        let host = NSHostingView(rootView: BotHomeComposer(focused: .constant(false)).environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 80, y: 80, width: 640, height: 180), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func settle() async throws { try await Task.sleep(for: .milliseconds(60)) }
        @MainActor func require(_ condition: @autoclosure () -> Bool, _ message: String) throws { if !condition() { throw RPCError(message) } }
        try await settle()
        let editor = all(host).compactMap { $0 as? ComposerTextView }.first!
        window.makeFirstResponder(editor)
        var records: [[String: Any]] = []
        func record(_ phase: String) { records.append(["phase": phase, "editor": editor.string, "draft": store.botSetup.goal, "marked": editor.hasMarkedText(), "canSubmit": store.canSubmitBotHome]) }
        editor.insertText("123", replacementRange: .init(location: NSNotFound, length: 0)); try await settle(); record("digits")
        try require(store.botSetup.goal == "123", "ASCII edit failed")
        store.botSetup.goal = ""; try await settle()
        editor.setMarkedText("n", selectedRange: .init(location: 1, length: 0), replacementRange: .init(location: NSNotFound, length: 0)); try await settle(); record("marked-n")
        editor.setMarkedText("ni", selectedRange: .init(location: 2, length: 0), replacementRange: .init(location: NSNotFound, length: 0)); try await settle(); record("marked-ni")
        editor.insertText("你", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle(); record("committed")
        try JSONSerialization.data(withJSONObject: records, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("native-ime.json"))
        try require(editor.string == "你" && store.botSetup.goal == "你" && store.canSubmitBotHome, "Chinese commit was lost: \(records)")
        var cases = ["digits", "multi-stage Chinese commit enables send"]
        @MainActor func marked(_ text: String) {
            editor.setMarkedText(text, selectedRange: .init(location: text.utf16.count, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
        }
        // Composition replaces the original selection, not the transient pinyin
        // range. Selection can contain multiple UTF-16 units per character.
        store.botSetup.goal = "前缀 👩🏽‍💻 后缀"; try await settle()
        let selection = (editor.string as NSString).range(of: "👩🏽‍💻")
        editor.setSelectedRange(selection); marked("zhongwen"); try await settle()
        store.botHomeInputError = "受控刷新"; try await settle()
        try require(editor.hasMarkedText() && editor.string.contains("zhongwen") && all(host).contains { $0 === editor }, "A Bot view refresh erased or remounted composition")
        editor.insertText("中文", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        try require(store.botSetup.goal == "前缀 中文 后缀" && editor.string == store.botSetup.goal, "IME selection replacement lost UTF-16 boundaries")
        cases.append("marked text survives Bot redraw; selected emoji replacement")

        editor.setSelectedRange(.init(location: editor.string.utf16.count, length: 0)); marked("quxiao")
        editor.setMarkedText("", selectedRange: .init(location: 0, length: 0), replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        try require(store.botSetup.goal == "前缀 中文 后缀", "Cancelled IME changed the committed draft")
        marked("abc"); editor.unmarkText(); try await settle()
        try require(store.botSetup.goal == "前缀 中文 后缀abc", "Focus/IME unmark failed to publish committed text")
        cases.append("cancel and unmark")

        // Template ownership must use the first native selection, even if its
        // text and the user's committed first character are identical.
        let reference = ArtifactDraftInsertion.replacing("用户正文", with: "你是参考要求", previous: nil)
        store.botSetup.goal = reference.text; store.botSetup.artifactDraftInsertion = reference.insertion; try await settle()
        editor.setSelectedRange(.init(location: 0, length: 0)); marked("ni")
        editor.insertText("你", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        let changed = ArtifactDraftInsertion.replacing(store.botSetup.goal, with: "新参考", previous: store.botSetup.artifactDraftInsertion)
        try require(changed.text == "你新参考\n用户正文", "IME prefix was absorbed into the automatic instruction range")
        editor.setSelectedRange(.init(location: 0, length: editor.string.utf16.count)); marked("nihao")
        editor.insertText("你好，这是完整重写", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        try require(store.botSetup.goal == "你好，这是完整重写" && store.botSetup.artifactDraftInsertion == nil, "Select All IME rewrite retained old template ownership")
        cases.append("exact template boundary and Select All ownership")

        editor.setSelectedRange(.init(location: editor.string.utf16.count, length: 0)); marked("jiu")
        store.botSetup.goal = "较新的草稿"; try await settle()
        editor.insertText("旧", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        try require(editor.string == "较新的草稿" && store.botSetup.goal == editor.string, "Stale IME commit overwrote a newer model draft")
        cases.append("newer draft wins")

        var messages: [[String: JSON]] = [], reject = true
        let rows: JSON = .object(["bots": .array([
            .object(["id": .string("ime-a"), "name": .string("甲"), "sessionID": .string("ime-sa"), "revision": .string("a1")]),
            .object(["id": .string("ime-b"), "name": .string("乙"), "sessionID": .string("ime-sb"), "revision": .string("b1")])]),
            "rooms": .array([.object(["id": .string("ime-room"), "name": .string("输入测试"), "memberIDs": .array([.string("ime-a"), .string("ime-b")]), "revision": .string("r1")])])])
        store.botTransport = { fields in
            if fields["action"]?.string == "message" {
                messages.append(fields)
                if reject { throw RPCError("Controlled admission failure") }
                return .object(["accepted": .bool(true), "client_event_id": fields["request_id"] ?? .null])
            }
            return rows
        }
        await store.refreshBotTeam(); store.selectBotHomeRecipient(.room("ime-room"), revision: "r1")
        store.botHomeInputError = nil
        store.botSetup.goal = ""; try await settle(); marked("nihao")
        editor.insertText("你好，开始工作", replacementRange: editor.markedRange()); editor.unmarkText(); try await settle()
        try require(store.canSubmitBotHome, "Committed Chinese did not enable the real send action")
        editor.submit?()
        for _ in 0..<100 { if messages.count == 1 && !store.isSubmitting { break }; try await Task.sleep(for: .milliseconds(20)) }
        try require(messages.count == 1 && messages[0]["text"]?.string == "你好，开始工作" && messages[0]["room_revision"]?.string == "r1", "Native submit lost Chinese or its recipient")
        try require(store.draft == "你好，开始工作" && store.botSetup.goal.isEmpty, "Failed send discarded the Chinese draft: draft=\(store.draft), goal=\(store.botSetup.goal), error=\(String(describing: store.botError)), submitting=\(store.isSubmitting)")
        reject = false; await store.send()
        try require(messages.count == 2 && messages[0]["request_id"] == messages[1]["request_id"] && store.draft.isEmpty, "Retry did not preserve the original request or confirm sending")
        cases.append("native Bot submit, failure retention and exact request retry")

        let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"
        // Exercise each production editor, including the unaffected Code editor.
        for mode in [WorkspaceMode.chat, .code, .bot] {
            store.newConversation(mode); store.sessionID = "ime-sa"; store.page = .conversation
            store.draft = ""; store.attachments = []
            if mode == .code {
                window.contentView = NSHostingView(rootView: CodeComposerView(home: false, branch: "").environmentObject(store).environmentObject(prefs))
            } else {
                window.contentView = NSHostingView(rootView: ComposerView().environmentObject(store).environmentObject(prefs))
            }
            try await settle()
            let input = all(window.contentView!).compactMap { $0 as? ComposerTextView }.first!
            window.makeFirstResponder(input)
            input.setMarkedText("ceshi", selectedRange: .init(location: 5, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
            input.insertText("测试中文 👩🏽‍💻", replacementRange: input.markedRange()); input.unmarkText(); try await settle()
            try require(input.string == "测试中文 👩🏽‍💻" && store.draft == input.string && store.canSend, "Chinese regression in \(mode)")
            let count = messages.count
            input.setSelectedRange(.init(location: input.string.utf16.count, length: 0))
            input.insertText("\n第二行", replacementRange: .init(location: NSNotFound, length: 0)); try await settle()
            try require(store.draft.hasSuffix("\n第二行") && messages.count == count, "Multiline edit submitted unexpectedly")
            store.draft = ""; try await settle()
            input.setMarkedText("jiu", selectedRange: .init(location: 3, length: 0), replacementRange: .init(location: NSNotFound, length: 0))
            store.sessionID = "new-destination-with-same-empty-draft"; try await settle()
            input.insertText("旧会话", replacementRange: input.markedRange()); input.unmarkText(); try await settle()
            try require(store.draft.isEmpty && input.string.isEmpty, "IME crossed a conversation boundary with identical drafts")
            cases.append("\(mode) production editor commit, send readiness, multiline and stale destination")
        }
        try JSONSerialization.data(withJSONObject: ["passed": true, "cases": cases, "scope": "Production AppKit editors and AppStore; isolated defaults/controlled Bot transport, no real model or user conversation"], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("regression.json"))
        print("PASS: Bot Chinese commit, exact ranges, redraw, cancellation, stale draft, submit/retry, and Chat/Code/Bot production editors")
    }
}

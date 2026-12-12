import AppKit

@main struct ComposerInputChecks {
    @MainActor static func main() {
        _ = NSApplication.shared
        let editor = ComposerTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 60))
        editor.placeholder = "想构建、修改或修复什么？"
        precondition(editor.showsPlaceholder)
        editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        precondition(editor.hasMarkedText() && !editor.showsPlaceholder)
        precondition(!editor.applyModelText(""), "A stale binding must not erase IME composition")
        precondition(editor.string == "nihao")
        editor.insertText("你好", replacementRange: editor.markedRange())
        editor.unmarkText()
        precondition(editor.string == "你好" && !editor.showsPlaceholder)
        precondition(editor.applyModelText(""))
        precondition(editor.showsPlaceholder)
        precondition(editor.applyModelText("一行文字\n第二行"))
        precondition(!editor.showsPlaceholder)
        editor.placeholder = "继续聊聊，或说说下一步。"
        precondition(!editor.showsPlaceholder && editor.string == "一行文字\n第二行")
        var submitted = 0, queued = 0, completed = 0
        editor.submit = { submitted += 1 }; editor.queue = { queued += 1 }
        editor.commandKey = { key in if key == 48 { completed += 1; return true }; return false }
        func key(_ code: UInt16, flags: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil, characters: code == 48 ? "\t" : "\r", charactersIgnoringModifiers: code == 48 ? "\t" : "\r", isARepeat: false, keyCode: code)!
        }
        editor.keyDown(with: key(36)); editor.keyDown(with: key(36, flags: .command)); editor.keyDown(with: key(48))
        precondition(submitted == 1 && queued == 1 && completed == 1)
        editor.keyDown(with: key(36, flags: .shift))
        precondition(submitted == 1 && queued == 1, "Shift Return must remain a newline")
        print("PASS: native placeholder, IME composition, stale model updates, commit, clear and multiline input")
    }
}

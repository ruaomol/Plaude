import ApplicationServices
import Darwin
import Foundation

/// A one-shot receipt for an exact, verified replacement in the live editor.
@MainActor
struct PiriVoiceEditUndo {
    private let original: PiriVoiceWriteback.Target
    private let edit: Evidence

    private struct Evidence {
        let postEditText: String
        let undoRange: NSRange
        let oldSelection: String

        init?<Identity>(anchor: PiriWritebackAnchor<Identity>, replacement: String) {
            guard let oldSelection = anchor.selectedText, !replacement.isEmpty,
                  let next = anchor.replacingSelection(with: replacement),
                  !next.utf16.elementsEqual(anchor.text.utf16),
                  next.utf16.count <= 128_000, replacement.utf16.count <= 12_000 else { return nil }
            self.postEditText = next
            self.undoRange = NSRange(location: anchor.range.location, length: replacement.utf16.count)
            self.oldSelection = oldSelection
        }

        func matches(_ text: String) -> Bool {
            postEditText.utf16.elementsEqual(text.utf16)
        }
    }

    static func verified(after target: PiriVoiceWriteback.Target, inserted replacement: String) -> Self? {
        guard let edit = Evidence(anchor: target.anchor, replacement: replacement),
              let live = PiriVoiceWriteback.capture(),
              live.windowBinding == target.windowBinding, live.anchor.field == target.anchor.field,
              edit.matches(live.anchor.text) else { return nil }
        let field = live.anchor.field.reference
        var rangeSettable = DarwinBoolean(false)
        var textSettable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(field, kAXSelectedTextRangeAttribute as CFString,
                                             &rangeSettable) == .success, rangeSettable.boolValue,
              AXUIElementIsAttributeSettable(field, kAXSelectedTextAttribute as CFString,
                                             &textSettable) == .success, textSettable.boolValue else { return nil }
        return .init(original: target, edit: edit)
    }

    func restore() async -> PiriVoiceWriteback.Insertion {
        guard !Task.isCancelled, let current = sameEditor() else { return .changed }
        let field = current.anchor.field.reference
        var range = CFRange(location: edit.undoRange.location, length: edit.undoRange.length)
        guard let selection = AXValueCreate(.cfRange, &range) else { return .unsupported }
        switch AXUIElementSetAttributeValue(field, kAXSelectedTextRangeAttribute as CFString, selection) {
        case .success: break
        case .cannotComplete: return .unverified
        default: return .unsupported
        }
        guard !Task.isCancelled, let selected = sameEditor(),
              selected.anchor.range == edit.undoRange,
              let revertedText = selected.anchor.replacingSelection(with: edit.oldSelection),
              revertedText.utf16.elementsEqual(original.anchor.text.utf16) else { return .changed }
        return await selected.insert(edit.oldSelection)
    }

    private func sameEditor() -> PiriVoiceWriteback.Target? {
        guard let current = PiriVoiceWriteback.capture(),
              current.windowBinding == original.windowBinding, current.anchor.field == original.anchor.field,
              edit.matches(current.anchor.text) else { return nil }
        return current
    }

    static func validateFixtures() throws {
        let original = PiriWritebackAnchor(process: 10, window: 1, field: 2, document: nil,
                                           windowTitle: "A", text: "A📝B", range: NSRange(location: 1, length: 2))
        let edit = Evidence(anchor: original, replacement: "日本語")
        guard edit?.undoRange == NSRange(location: 1, length: 3), edit?.oldSelection == "📝",
              edit?.matches("A日本語B") == true, edit?.matches("A日本語B!") == false,
              Evidence(anchor: original, replacement: "📝") == nil else {
            throw NSError(domain: "PiriVoiceEditUndo", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Voice edit undo failed exact UTF-16 replacement checks."
            ])
        }
    }
}

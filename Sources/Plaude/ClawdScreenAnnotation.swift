import Foundation

/// A page's speech is held in AppStore until its confirmed image is ready.
/// These are utterance boundaries, not audio timestamps or per-stroke alignment.
struct ClawdScreenAnnotationSession {
    let id = UUID()
    let profile: String
    let lifetime: String
    let session: String
    let inputOwner: String
    var reviewing = false
    var saving = false
    var selectedPageID: String?
    var editingID = UUID()
    var utteranceActive = false
    var utterances: [String] = []
    var partial = ""

    mutating func confirm(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { utterances.append(text) }
        partial = ""; utteranceActive = false
    }
    var narration: String { utterances.joined(separator: "\n") }
}

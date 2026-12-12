import Foundation

/// Saved independently from the parent conversation by AppStore. Pi owns
/// inference; no side answer is written into the parent's transcript or draft.
struct CodeSideChatState: Codable {
    struct Entry: Identifiable, Codable {
        var id: UUID
        var question: String
        var answer: String?
        var failure: String?
    }
    var draft = ""
    var entries: [Entry] = []
    var pending: UUID?
    var isPresented = false
    var error: String?
}

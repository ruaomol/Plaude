import Foundation

public struct SelectionQuote: Identifiable, Equatable {
    public let id: UUID
    public let text: String
    public let source: String
    public init(text: String, source: String, id: UUID = UUID()) {
        self.id = id; self.text = text; self.source = source
    }
    /// Canonical Markdown survives ACP replay, editing, copying and forks.
    /// The model and the visible user message receive the same quoted text.
    public static func prompt(_ question: String, quotes: [SelectionQuote]) -> String {
        guard !quotes.isEmpty else { return question }
        let blocks = quotes.map { quote in
            quote.text.split(separator: "\n", omittingEmptySubsequences: false).map { "> " + $0 }.joined(separator: "\n")
        }
        return (blocks + [question]).joined(separator: "\n\n")
    }
}

public struct SelectionQuoteDrafts {
    private var values: [String:[SelectionQuote]] = [:]
    public init() {}
    public subscript(session: String) -> [SelectionQuote] {
        get { values[session] ?? [] }
        set { if newValue.isEmpty { values.removeValue(forKey: session) } else { values[session] = newValue } }
    }
    @discardableResult public mutating func add(_ text: String, source: String, session: String) -> Bool {
        // A continued reading card includes the selection and its exchanges.
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 48000 else { return false }
        let current = self[session]
        if current.contains(where: { $0.text == text }) { return true }
        guard current.count < 5, current.reduce(0, { $0 + $1.text.count }) + text.count <= 64000 else { return false }
        values[session, default: []].append(.init(text: text, source: source))
        return true
    }
    public mutating func remove(_ id: UUID, session: String) { values[session]?.removeAll { $0.id == id } }
}

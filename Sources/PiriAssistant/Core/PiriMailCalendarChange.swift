import Foundation

struct PiriMailEvidence {
    let source: URL
    let subject: String
    let body: String

    func verifiedQuote(_ requested: Any?) -> String? {
        guard source.scheme == "message", let quote = requested as? String else { return nil }
        let excerpt = Self.normalized(quote)
        guard (8...500).contains(excerpt.count), Self.normalized(body).contains(excerpt) else { return nil }
        return excerpt
    }

    private static func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct PiriMailCalendarChange: Codable, Equatable, Sendable {
    struct Original: Codable, Equatable, Sendable {
        let id: String
        let occurrence: Date?
        let start: Date
        let end: Date
        let timeZone: TimeZone
    }

    let source: URL
    let subject: String
    let quote: String
    let title: String
    let calendarID: String
    let calendarName: String
    let original: Original?
    let start: Date
    let end: Date
    let timeZone: TimeZone

    static func selfTest() throws {
        let source = URL(string: "message://%3Cpiri-fixture@example.invalid%3E")!
        let evidence = Self.fixture(source: source)
        guard evidence.verifiedQuote("Moved to   Friday 16:00 UTC.") == "Moved to Friday 16:00 UTC.",
              evidence.verifiedQuote("Moved to Monday 16:00 UTC.") == nil,
              evidence.verifiedQuote("Friday") == nil,
              Self.fixture(source: URL(fileURLWithPath: "/tmp/mail-fixture")).verifiedQuote(
                "Moved to Friday 16:00 UTC."
              ) == nil else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
    }

    private static func fixture(source: URL) -> PiriMailEvidence {
        .init(source: source, subject: "Review rescheduled", body: "Hello\n\nMoved to\nFriday 16:00 UTC.\nThanks.")
    }
}

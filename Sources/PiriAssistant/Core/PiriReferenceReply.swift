import Foundation

struct PiriWorldTimeReply: Codable, Equatable, Sendable {
    let zone: String
    let date: String
    let time: String
    let offset: String
    let isConversion: Bool

    init(instant: Date, timeZone: TimeZone, isConversion: Bool) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone

        zone = timeZone.identifier
        formatter.dateFormat = "yyyy-MM-dd"
        date = formatter.string(from: instant)
        formatter.dateFormat = "HH:mm:ss"
        time = formatter.string(from: instant)
        formatter.dateFormat = "xxxxx"
        offset = formatter.string(from: instant)
        self.isConversion = isConversion
    }

    var text: String { "\(zone) · \(date) \(time) \(offset)" }
}

struct PiriDefinitionReply: Codable, Equatable, Sendable {
    let term: String
    let definition: String

    var text: String { "macOS 词典 · \(term)\n\(definition)" }

    var preview: String {
        let prefix = definition.prefix(130)
        var remainingBreaks = 3
        let preview = prefix.prefix { character in
            if character.isNewline { remainingBreaks -= 1 }
            return remainingBreaks > 0
        }
        return String(preview)
    }
}

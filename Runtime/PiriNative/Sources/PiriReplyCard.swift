import Foundation

/// Presentation data supplied by tools that actually ran in the current turn.
enum PiriReplyCard: Codable, Equatable, Sendable {
    case files(Files), action(Action), link(URL)
    struct Files: Codable, Equatable, Sendable {
        struct Item: Codable, Equatable, Sendable, Identifiable {
            let url: URL
            let isDirectory: Bool

            var id: URL { url }
        }

        let title: String
        let detail: String
        let items: [Item]
        var hasMore = false
    }

    struct Action: Codable, Equatable, Sendable {
        let title: String
        let detail: String
        let symbol: String
        var destination: URL? = nil
    }
}

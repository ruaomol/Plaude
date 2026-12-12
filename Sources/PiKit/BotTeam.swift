import Foundation

/// Accessory IDs are carried by the existing avatarShape field.
public enum BotAvatarAccessory: String, CaseIterable {
    case none, band, beanie, bow, cat, crown, fedora, flower, halo
    case hard, headphones, party, top, wizard

    private static let legacy: [String: Self] = [
        "blob": .none, "square": .hard, "circle": .headphones,
        "triangle": .wizard, "hexagon": .crown, "diamond": .fedora,
        "star": .party, "cloud": .beanie, "sparkle": .halo,
        "clover": .cat, "heart": .bow, "teardrop": .band,
        "tablet": .headphones, "house": .top
    ]

    public init?(stored value: String) {
        guard let accessory = Self(rawValue: value) ?? Self.legacy[value] else { return nil }
        self = accessory
    }
}

public enum CoworkerAITool: String, CaseIterable, Codable, Sendable {
    case pi, codex, antigravity

    public var title: String {
        switch self {
        case .pi: "Pi"
        case .codex: "Codex"
        case .antigravity: "Antigravity"
        }
    }
}

public struct BotCoworker: Identifiable, Equatable {
    public let id: String, name: String, role: String, instructions: String
    public let sessionID: String, workspace: String, revision: String
    public let avatarShape: String, avatarColor: String
    public let createdAt: Double
    public let archived: Bool
    public let pinned: Bool
    public let aiTool: CoworkerAITool
    public let model: String, piModel: String, effort: String, approvalPolicy: String
    public let readError: String
    public let creating: Bool
    public let clearing: Bool
    public init(_ row: JSON) {
        id = row["id"].string; name = row["name"].string; role = row["role"].string
        instructions = row["instructions"].string; sessionID = row["sessionID"].string
        workspace = row["workspace"].string; revision = row["revision"].string.isEmpty ? String(row["revision"].integer ?? 0) : row["revision"].string
        archived = row["archived"] == .bool(true)
        pinned = row["pinned"] == .bool(true)
        // Plaude owns Bot execution now. Legacy provider values are decoded as
        // Pi so an old profile can continue without reopening a second backend.
        aiTool = .pi
        model = row["model"].string
        piModel = row["piModel"].string.isEmpty ? row["model"].string : row["piModel"].string
        effort = row["effort"].string.isEmpty ? "medium" : row["effort"].string
        approvalPolicy = row["approvalPolicy"].string.isEmpty ? ([.codex, .antigravity].contains(aiTool) ? "never" : "on-request") : row["approvalPolicy"].string
        readError = row["readError"].string
        creating = row["creating"] == .bool(true)
        clearing = !row["cleanupFence"].string.isEmpty
        avatarShape = (BotAvatarAccessory(stored: row["avatarShape"].string) ?? .none).rawValue
        avatarColor = row["avatarColor"].string.isEmpty ? "clay" : row["avatarColor"].string
        if case .number(let value) = row["createdAt"] { createdAt = value } else { createdAt = 0 }
    }
}

public struct BotRoom: Identifiable, Equatable {
    public let id: String, name: String, leadID: String, revision: String
    public let memberIDs: [String]
    public let sessions: [String: String]
    public init(_ row: JSON) {
        id = row["id"].string; name = row["name"].string; leadID = row["leadID"].string
        memberIDs = row["memberIDs"].array.map(\.string)
        revision = row["revision"].string.isEmpty ? String(row["revision"].integer ?? 0) : row["revision"].string
        if case .object(let values) = row["sessions"] { sessions = values.mapValues(\.string) }
        else { sessions = [:] }
    }
}

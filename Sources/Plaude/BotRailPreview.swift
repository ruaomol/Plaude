import Foundation
import PiKit

struct BotRailPreviewTarget: Equatable {
    let profile: String, kind: String, id: String, revision: String, session: String, name: String
    var key: String { kind + ":" + id }
    var archiveKey: String { kind == "room" ? "room:" + id : "bot:" + session }
}

struct BotRailPreviewEntry: Equatable {
    var source: String, text: String, atMs: Double = 0, role = "assistant", speakerID = "", speakerName = ""
    static func excerpt(_ source: String) -> String {
        var text = String(source.prefix(4096))
        text = text.replacingOccurrences(of: #"(?s)```.*?(?:```|$)|~~~.*?(?:~~~|$)"#, with: "", options: .regularExpression)
        text = LocalArtifact.compactFileLinks(in: text)
        text = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"<[^>]*>|[`*_]"#, with: "", options: .regularExpression)
        return String(text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(600))
    }
    var visible: Bool { !Self.excerpt(text).isEmpty }
    func snapshot(_ target: BotRailPreviewTarget) -> [String: Any] {
        ["id": target.id, "kind": target.kind, "revision": target.revision, "rosterRevision": target.revision,
         "sessionID": target.session, "name": target.name, "source": source, "text": Self.excerpt(text),
         "atMs": atMs, "role": role, "speakerID": speakerID, "speakerName": speakerName]
    }
    static func latest(items: [TranscriptItem], speaker: String, name: String) -> Self? {
        var process = false
        // Only the requested conversation's bounded tail, never a projection
        // of every loaded conversation or an entire transcript regrouping.
        for item in items.suffix(96).reversed() {
            if item.kind == .tool || item.kind == .thought { process = true; continue }
            if item.kind == .assistant && process { continue }
            guard item.kind == .assistant || item.kind == .user else { continue }
            let role = item.botOperationalOrigin != nil ? "system" : item.kind == .user ? "user" : "assistant"
            let line = Self(source: "reply", text: item.text, atMs: (item.timestamp?.timeIntervalSince1970 ?? 0) * 1000,
                            role: role,
                            speakerID: item.kind == .user ? "" : speaker, speakerName: item.kind == .user ? "" : name)
            if line.visible { return line }
        }
        return nil
    }
    static func number(_ json: JSON) -> Double { if case .number(let value) = json, value.isFinite { return value }; return 0 }
}

struct BotRailPreviewCacheEntry {
    let target: BotRailPreviewTarget
    let value: BotRailPreviewEntry
    let at: Date
}

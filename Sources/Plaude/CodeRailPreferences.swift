import Foundation
import PiKit

struct CodeRailPreferences: Codable {
    struct Fold: Codable { var collapsed: [String] = []; var expanded: [String] = [] }
    static let sections = ["environment", "goal", "connectors", "context", "flask", "progress", "outputs", "pullRequests", "servers", "backgroundTasks", "settings", "usage"]
    var hidden: [String] = []
    var order: [String] = []
    var startsOpen: [String: Bool] = [:]
    var foldsBySession: [String: Fold] = [:]
    var projection: [String: Any] {
        ["hidden": hidden, "order": order, "startsOpen": startsOpen,
         "foldsBySession": foldsBySession.mapValues { ["collapsed": $0.collapsed, "expanded": $0.expanded] }]
    }
    mutating func apply(_ command: JSON, session: String) -> Bool {
        let kind = command["kind"].string, scope = command["scope"].string, section = command["section"].string
        if ["open", "all", "reset"].contains(kind), scope != session && scope != "session-rail" { return false }
        switch kind {
        case "open":
            guard Self.sections.contains(section), case .bool(let open) = command["open"] else { return false }
            if scope != "session-rail" || command["byHand"] != .bool(true) {
                var fold = foldsBySession[scope] ?? Fold()
                fold.collapsed.removeAll { $0 == section }; fold.expanded.removeAll { $0 == section }
                if open { fold.expanded.append(section) } else { fold.collapsed.append(section) }
                foldsBySession[scope] = fold
            }
            if command["byHand"] == .bool(true) { startsOpen[section] = open }
        case "all":
            guard case .bool(let open) = command["open"] else { return false }
            foldsBySession[scope] = Fold(collapsed: open ? []:Self.sections, expanded: open ? Self.sections:[])
        case "hidden":
            guard Self.sections.contains(section), case .bool(let hide) = command["hidden"] else { return false }
            hidden.removeAll { $0 == section }; if hide { hidden.append(section) }
        case "order":
            let values = command["order"].array.map(\.string)
            guard !values.isEmpty, values.count == Set(values).count, values.allSatisfy(Self.sections.contains) else { return false }
            order = values
        case "reset": hidden = []; order = []; startsOpen = [:]; foldsBySession.removeValue(forKey: scope)
        default: return false
        }
        if foldsBySession.count > 100 {
            for id in foldsBySession.keys.sorted() where id != session && id != "session-rail" {
                foldsBySession.removeValue(forKey: id); if foldsBySession.count <= 100 { break }
            }
        }
        return true
    }
}

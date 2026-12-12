import Foundation

public struct AntigravityToolLocation: Codable, Equatable, Sendable {
    public let path: String
    public var line: Int?
    public var endLine: Int?
}

public struct AntigravityDiffStats: Codable, Equatable, Sendable {
    public let added: Int
    public let removed: Int
}

public struct AntigravityToolDiff: Codable, Equatable, Sendable {
    public let path: String
    public let preview: String
    public let added: Int
    public let removed: Int
}

public struct AntigravityToolPresentation: Codable, Equatable, Sendable {
    public var name = ""
    public var kind = "other"
    public var output: String?
    public var description: String?
    public var command: String?
    public var cwd: String?
    public var exitCode: Int?
    public var durationMs: Double?
    public var endedAt: Date?
    public var locations: [AntigravityToolLocation]?
    public var diffs: [AntigravityToolDiff]?

    public var diffStats: AntigravityDiffStats? {
        diffs.map { changes in
            .init(added: changes.reduce(0) { $0 + $1.added }, removed: changes.reduce(0) { $0 + $1.removed })
        }
    }

    public var diffPreview: String? {
        diffs?.map(\.preview).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    public func skillName(path: String, input: JSON) -> String? {
        if !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if url.lastPathComponent.caseInsensitiveCompare("SKILL.md") == .orderedSame {
                return url.deletingLastPathComponent().lastPathComponent
            }
        }
        let normalized = name.lowercased().replacingOccurrences(of: "-", with: "_")
        guard normalized.hasPrefix("skill_") || normalized == "skill" ||
            ["activate_skill", "load_skill", "read_skill", "use_skill", "list_skills"].contains(normalized) else { return nil }
        return ["name", "skill_name", "skillName", "skill"].lazy.map { input[$0].string }.first { !$0.isEmpty } ?? ""
    }

    mutating func apply(_ update: JSON, observedAt: Date?) {
        if !update["name"].string.isEmpty { name = update["name"].string }
        if !update["kind"].string.isEmpty { kind = update["kind"].string }
        let input = update["rawInput"], result = update["rawOutput"]
        description = Self.firstString([update["description"], input["Description"], input["description"]]) ?? description
        if kind == "execute" {
            command = Self.firstString([input["CommandLine"], input["command_line"], input["commandLine"], input["command"],
                                        result["commandLine"], result["command_line"]]) ?? command
            cwd = Self.firstString([input["Cwd"], input["WorkingDirectory"], input["working_dir"], input["workingDir"], input["cwd"],
                                    result["workingDir"], result["working_dir"]]) ?? cwd
            exitCode = [result["exitCode"], result["exit_code"]].lazy.compactMap(Self.integer).first ?? exitCode
            // ACP's terminal content carries an ID. Output comes from the reported result.
            let streams = [result["stdout"].string, result["stderr"].string].filter { !$0.isEmpty }
            output = Self.firstString([result["combinedOutput"], result["combined_output"], .string(streams.joined(separator: "\n")),
                                       result, result["output"]]) ?? output
        }
        for value in [update["durationMs"], result["durationMs"], result["duration_ms"]] {
            if case .number(let duration) = value, duration.isFinite, duration >= 0 {
                durationMs = duration
                break
            }
        }
        if ["completed", "failed", "cancelled", "stopped"].contains(update["status"].string) {
            let nativeEnd = [update["endedAtMs"], update["completedAtMs"], result["completedAtMs"]]
                .lazy.compactMap(Self.millisecondDate).first
            endedAt = nativeEnd ?? endedAt ?? observedAt
        }
        let diffs = update["content"].array.filter { $0["type"].string == "diff" }
        updateLocations(update["locations"], input: input, diffs: diffs)
        if !diffs.isEmpty { updateDiffs(diffs) }
    }

    private mutating func updateLocations(_ reported: JSON, input: JSON, diffs: [JSON]) {
        var updated = locations ?? []
        if case .array(let rows) = reported {
            let prior = updated
            updated = rows.compactMap { row in
                guard let path = Self.firstString([row["path"]]) else { return nil }
                let previous = kind == "read" ? prior.first { $0.path == path } : nil
                let line = Self.line(row["line"]) ?? previous?.line
                let end = line == previous?.line ? previous?.endLine : nil
                return AntigravityToolLocation(path: path, line: line, endLine: end)
            }
        }
        let explicitTarget = ["read", "edit", "delete", "move", "search"].contains(kind)
            ? Self.firstString([input["AbsolutePath"], input["TargetFile"], input["Path"], input["path"], input["file_path"]])
            : nil
        if let explicitTarget, !updated.contains(where: { $0.path == explicitTarget }) {
            updated.append(.init(path: explicitTarget, line: nil, endLine: nil))
        }
        for diff in diffs {
            if let path = Self.firstString([diff["path"]]), !updated.contains(where: { $0.path == path }) {
                updated.append(.init(path: path, line: nil, endLine: nil))
            }
        }
        // Antigravity's read arguments specify the requested line window. Edit arguments
        // use the same field names for search bounds, so those are not patch coordinates.
        if kind == "read", let target = explicitTarget ?? (updated.count == 1 ? updated.first?.path : nil),
           let index = updated.firstIndex(where: { $0.path == target }) {
            let start = Self.line(input["StartLine"]) ?? Self.line(input["start_line"])
            let end = Self.line(input["EndLine"]) ?? Self.line(input["end_line"])
            if let start { updated[index].line = updated[index].line ?? start }
            if let start = updated[index].line, let end, end >= start { updated[index].endLine = end }
        }
        if !updated.isEmpty || !reported.isNull { locations = updated }
    }

    private mutating func updateDiffs(_ diffs: [JSON]) {
        let byteCount = diffs.reduce(0) { $0 + $1["oldText"].string.utf8.count + $1["newText"].string.utf8.count }
        guard byteCount <= 262_144 else { self.diffs = nil; return }
        let changes = diffs.compactMap(Self.diff)
        self.diffs = changes.count == diffs.count ? changes : nil
    }

    private static func diff(_ value: JSON) -> AntigravityToolDiff? {
        guard let path = firstString([value["path"]]), case .string(let newText) = value["newText"] else { return nil }
        let oldText: String
        switch value["oldText"] {
        case .null: oldText = ""
        case .string(let text): oldText = text
        default: return nil
        }
        guard oldText.utf8.count <= 65_536, newText.utf8.count <= 65_536,
              !oldText.hasPrefix("[Earlier output truncated]"), !newText.hasPrefix("[Earlier output truncated]") else { return nil }
        let old = lines(oldText), new = lines(newText)
        guard old.count <= 1_000, new.count <= 1_000 else { return nil }
        let changes = new.difference(from: old)
        let removed = Set(changes.removals.compactMap { change -> Int? in
            if case .remove(let index, _, _) = change { return index }
            return nil
        })
        let added = Set(changes.insertions.compactMap { change -> Int? in
            if case .insert(let index, _, _) = change { return index }
            return nil
        })
        guard !removed.isEmpty || !added.isEmpty else { return .init(path: path, preview: "", added: 0, removed: 0) }
        var preview = ["--- " + path, "+++ " + path]
        var before = 0, after = 0
        while before < old.count || after < new.count {
            if removed.contains(before) {
                preview.append("-" + old[before]); before += 1
            } else if added.contains(after) {
                preview.append("+" + new[after]); after += 1
            } else {
                preview.append(" " + old[before]); before += 1; after += 1
            }
        }
        return .init(path: path, preview: preview.joined(separator: "\n"), added: added.count, removed: removed.count)
    }

    private static func lines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var values = normalized.components(separatedBy: "\n")
        if values.last?.isEmpty == true { values.removeLast() }
        return values
    }

    private static func firstString(_ values: [JSON]) -> String? {
        values.lazy.map(\.string).first { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func integer(_ value: JSON) -> Int? {
        if case .number(let number) = value { return Int(exactly: number) }
        return Int(value.string)
    }

    private static func line(_ value: JSON) -> Int? {
        guard let line = integer(value), (1...Int(UInt32.max)).contains(line) else { return nil }
        return line
    }

    static func millisecondDate(_ value: JSON) -> Date? {
        guard case .number(let milliseconds) = value, milliseconds.isFinite, milliseconds > 0 else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1_000)
    }
}

public extension Transcript {
    mutating func applyAntigravity(_ update: JSON, observedAt: Date? = nil) {
        // Retain the existing chunk, timing and native tool-call identity rules.
        apply(update, observedAt: observedAt)
        switch update["sessionUpdate"].string {
        case "tool_call", "tool_call_update":
            guard let index = items.lastIndex(where: { $0.kind == .tool && $0.id == update["toolCallId"].string }) else { return }
            if items[index].input.isNull && !update["args"].isNull {
                items[index].input = update["args"]
            }
            var tool = items[index].antigravityTool ?? AntigravityToolPresentation()
            tool.apply(update, observedAt: observedAt)
            items[index].antigravityTool = tool
            if let nativeStart = AntigravityToolPresentation.millisecondDate(update["startedAtMs"]) {
                items[index].timestamp = nativeStart
            }
        case "plan":
            let turnID = items.last(where: { $0.kind == .user })?.id ?? "initial"
            let id = "antigravity-plan:" + turnID
            let entries = update["entries"].array.compactMap { entry -> JSON? in
                let content = entry["content"].string, status = entry["status"].string
                guard !content.isEmpty, ["pending", "in_progress", "completed"].contains(status) else { return nil }
                return .object(["content": .string(content), "status": .string(status)])
            }
            if let index = items.lastIndex(where: { $0.id == id && $0.codePlan != nil }) {
                if entries.isEmpty { items.remove(at: index) }
                else { items[index].codePlan = entries }
            } else if !entries.isEmpty {
                endTurn(at: observedAt ?? .now)
                var item = TranscriptItem(id: id, kind: .tool, status: "completed")
                item.codePlan = entries
                item.timestamp = observedAt
                items.append(item)
            }
        default: break
        }
    }

    mutating func finishAntigravityTurn(toolStatus: String? = nil) {
        if let toolStatus, let user = items.lastIndex(where: { $0.kind == .user }) {
            for index in items.indices.dropFirst(user + 1) where items[index].antigravityTool != nil && items[index].isToolPending {
                items[index].status = toolStatus
            }
        }
        endTurn()
    }
}

import Foundation

/// Match real typed tool results to ACP's per-load presentation IDs. Pi
/// allocates different IDs on replay, so identity is turn + tool + invocation.
public enum ToolPresentationIndex {
    /// The Pi tool result itself is durable on replay; the old desktop bridge
    /// is not the owner of Pi's tool presentations.
    public static func inlineSkills(_ item: TranscriptItem) -> JSON? {
        guard item.kind == .tool, item.toolName == "skills_list", item.status == "completed" else { return nil }
        for block in item.content.prefix(4) {
            let content = block["type"].string == "content" ? block["content"] : block
            guard content["type"].string == "text", let data = content["text"].string.data(using: .utf8),
                  data.count <= 130_000, let value = try? JSONDecoder().decode(JSON.self, from: data),
                  value["type"].string == "skills", value["success"] == .bool(true),
                  case .array(let rows) = value["skills"], rows.count <= 40,
                  case .number(let total) = value["total"], total.isFinite, total >= Double(rows.count),
                  total <= 10_000, total.rounded(.down) == total else { continue }
            var seen = Set<String>(), clean: [JSON] = []
            for row in rows {
                let name = row["name"].string
                guard name.range(of: #"^[a-zA-Z0-9][a-zA-Z0-9_.:-]{0,99}$"#, options: .regularExpression) != nil,
                      seen.insert(name).inserted else { continue }
                clean.append(.object(["name": .string(name), "description": .string(String(row["description"].string.prefix(600)))]))
            }
            guard clean.count == rows.count else { continue }
            return .object(["type": .string("skills"), "skills": .array(clean), "total": .number(total),
                            "truncated": .bool(total > Double(clean.count))])
        }
        return nil
    }
    public static func project(items: [TranscriptItem], records: JSON, current: [String: JSON] = [:]) -> [String: JSON] {
        var ordinal = -1, counts: [String: Int] = [:], output: [String: JSON] = [:]
        for item in items {
            if item.kind == .user { ordinal += 1; counts = [:] }
            guard item.kind == .tool, ["skills_list", "todo", "todo_list", "image_generate"].contains(item.toolName) else { continue }
            let occurrence = counts[item.toolName, default: 0]; counts[item.toolName] = occurrence + 1
            guard ["completed", "failed"].contains(item.status) else { continue }
            if let inline = inlineSkills(item) { output[item.id] = inline; continue }
            // A live receipt can arrive after the history request's read began.
            if item.toolName == "image_generate", let update = current[item.id], update["type"].string == "image_generation" {
                output[item.id] = update; continue
            }
            guard let record = records.array.first(where: {
                $0["ordinal"].integer == ordinal && $0["toolName"].string == item.toolName && $0["occurrence"].integer == occurrence
            }) else { continue }
            let payload = record["presentation"]
            if item.toolName == "image_generate", payload["type"].string == "image_generation" { output[item.id] = payload; continue }
            guard item.toolName == "skills_list" && payload["type"].string == "skills" || ["todo", "todo_list"].contains(item.toolName) && payload["type"].string == "tasks" else { continue }
            output[item.id] = payload
        }
        return output
    }
}

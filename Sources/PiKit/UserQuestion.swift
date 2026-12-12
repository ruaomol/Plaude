import Foundation

/// A normalized interactive field derived from JSON Schema (ACP `elicitation/create`
/// single-field or multi-field forms, Pi `clarify`, or MCP elicitations).
public struct UserQuestionField: Equatable, Sendable {
    public let name: String
    public let label: String
    public let description: String
    public let kind: String // "single", "multi", "text", "textarea", "secret", "number", "integer", "boolean", "date", "time", "datetime"
    public let required: Bool
    public let choices: [String]
    public let choiceDescriptions: [String: String]
    public let allowCustom: Bool
    public let isSecret: Bool
    public let multiline: Bool
    public let placeholder: String
    public let defaultValue: JSON
    public let minimum: Double?
    public let maximum: Double?
    public let step: Double?
    public let unit: String
    public let format: String
    public let schema: JSON

    public var wire: JSON {
        var object: [String: JSON] = [
            "name": .string(name),
            "label": .string(label),
            "kind": .string(kind),
            "required": .bool(required),
            "allowCustom": .bool(allowCustom),
            "isSecret": .bool(isSecret),
            "multiline": .bool(multiline)
        ]
        if !description.isEmpty { object["description"] = .string(description) }
        if !placeholder.isEmpty { object["placeholder"] = .string(placeholder) }
        if !defaultValue.isNull { object["default"] = defaultValue }
        if let minimum { object["minimum"] = .number(minimum) }
        if let maximum { object["maximum"] = .number(maximum) }
        if let step { object["step"] = .number(step) }
        if !unit.isEmpty { object["unit"] = .string(unit) }
        if !format.isEmpty { object["format"] = .string(format) }
        if !choices.isEmpty {
            object["options"] = .array(choices.map { label in
                var option: [String: JSON] = ["id": .string(label), "label": .string(label)]
                if let detail = choiceDescriptions[label], !detail.isEmpty { option["description"] = .string(detail) }
                return .object(option)
            })
        }
        return .object(object)
    }

    public static func parse(name: String, schema: JSON, required: Bool) -> UserQuestionField? {
        let type = schema["type"].string
        guard ["string", "array", "number", "integer", "boolean"].contains(type) else { return nil }
        let multiple = type == "array"
        let itemSchema = multiple ? schema["items"] : schema
        if multiple {
            let itemType = itemSchema["type"].string
            guard itemType.isEmpty || itemType == "string" else { return nil }
        }
        var choices: [String] = []
        var descriptions: [String: String] = [:]
        let rawEnum = itemSchema["enum"].array
        let rawEnumNames = itemSchema["enumNames"].array
        let rawOneOf = (itemSchema["oneOf"].array.isEmpty ? itemSchema["anyOf"].array : itemSchema["oneOf"].array)
        if !rawEnum.isEmpty {
            for (idx, entry) in rawEnum.enumerated() where !entry.string.isEmpty {
                let value = entry.string
                choices.append(value)
                if idx < rawEnumNames.count, !rawEnumNames[idx].string.isEmpty, rawEnumNames[idx].string != value {
                    descriptions[value] = rawEnumNames[idx].string
                }
            }
        } else if !rawOneOf.isEmpty {
            for entry in rawOneOf {
                let value = entry["const"].string.isEmpty ? entry["title"].string : entry["const"].string
                guard !value.isEmpty else { continue }
                choices.append(value)
                let desc = entry["description"].string
                if !desc.isEmpty { descriptions[value] = desc }
            }
        }
        let format = schema["format"].string.lowercased()
        let isSecret = schema["isSecret"] == .bool(true) || schema["writeOnly"] == .bool(true) || format == "password"
        let multiline = schema["multiline"] == .bool(true) || format == "textarea" || format == "multiline"
        let allowCustom: Bool
        if case .bool(let explicit) = schema["isOther"] { allowCustom = explicit }
        else if case .bool(let explicit) = schema["allowCustom"] { allowCustom = explicit }
        else { allowCustom = !choices.isEmpty }
        let minimum: Double? = { if case .number(let n) = schema["minimum"], n.isFinite { return n }; return nil }()
        let maximum: Double? = { if case .number(let n) = schema["maximum"], n.isFinite { return n }; return nil }()
        let step: Double? = {
            if case .number(let n) = schema["multipleOf"], n.isFinite, n > 0 { return n }
            if case .number(let n) = schema["step"], n.isFinite, n > 0 { return n }
            return type == "integer" ? 1 : nil
        }()
        let kind: String
        switch type {
        case "boolean": kind = "boolean"
        case "integer": kind = "integer"
        case "number": kind = "number"
        case "array": kind = choices.isEmpty ? "textarea" : "multi"
        default:
            if !choices.isEmpty { kind = "single" }
            else if isSecret { kind = "secret" }
            else if format == "date" { kind = "date" }
            else if format == "time" { kind = "time" }
            else if format == "date-time" || format == "datetime" { kind = "datetime" }
            else if multiline { kind = "textarea" }
            else { kind = "text" }
        }
        return UserQuestionField(
            name: name,
            label: schema["title"].string.isEmpty ? name : schema["title"].string,
            description: schema["description"].string,
            kind: kind,
            required: required,
            choices: choices,
            choiceDescriptions: descriptions,
            allowCustom: allowCustom,
            isSecret: isSecret,
            multiline: multiline,
            placeholder: schema["placeholder"].string.isEmpty ? schema["examples"].array.first?.string ?? "" : schema["placeholder"].string,
            defaultValue: schema["default"],
            minimum: minimum,
            maximum: maximum,
            step: step,
            unit: schema["unit"].string,
            format: format,
            schema: schema
        )
    }

    public func accepts(_ value: JSON) -> Bool {
        if value.isNull { return !required }
        switch kind {
        case "boolean":
            if case .bool = value { return true }
            return false
        case "integer", "number":
            let numeric: Double
            switch value {
            case .number(let n): numeric = n
            case .string(let s):
                guard let parsed = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
                numeric = parsed
            default: return false
            }
            guard numeric.isFinite else { return false }
            if kind == "integer", numeric.rounded() != numeric { return false }
            if let minimum, numeric < minimum { return false }
            if let maximum, numeric > maximum { return false }
            return true
        case "multi":
            switch value {
            case .array(let items):
                guard !items.isEmpty, items.count <= 100 else { return false }
                return items.allSatisfy { Self.validText($0) }
            case .string:
                return allowCustom && Self.validText(value)
            default:
                return false
            }
        case "single":
            guard Self.validText(value) else { return false }
            if !allowCustom, !choices.isEmpty { return choices.contains(value.string) }
            return true
        default:
            return Self.validText(value)
        }
    }

    public static func validText(_ value: JSON) -> Bool {
        guard case .string(let text) = value else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && text.utf8.count <= 32_000 && !text.unicodeScalars.contains("\0")
    }
}

/// Pi / ACP / MCP `elicitation/create` schema; answers go back on the request ID.
public struct UserQuestionRequest: Identifiable, Equatable, Sendable {
    public let rpcID: JSON
    public let sessionID: String
    public let message: String
    public let schema: JSON
    public let requestedSchema: JSON
    public let fields: [UserQuestionField]
    public let singleAnswerKey: String?
    public var id: String { sessionID + ":" + rpcID.pretty }
    public var isMultiField: Bool { singleAnswerKey == nil && !fields.isEmpty }
    public var primaryField: UserQuestionField? { fields.first }
    public var multiple: Bool { !isMultiField && (primaryField?.kind == "multi" || schema["type"].string == "array") }
    public var choices: [String] {
        guard !isMultiField else { return [] }
        if let primary = primaryField { return primary.choices }
        return (multiple ? schema["items"]["enum"] : schema["enum"]).array.map(\.string)
    }
    public var inputKind: String {
        if isMultiField { return "form" }
        return primaryField?.kind ?? (choices.isEmpty ? "text" : multiple ? "multi" : "single")
    }
    public var allowCustom: Bool {
        if isMultiField { return false }
        return primaryField?.allowCustom ?? !choices.isEmpty
    }
    public var isSecret: Bool { primaryField?.isSecret ?? false }
    public var wireMeta: [String: JSON] {
        var meta: [String: JSON] = [
            "inputKind": .string(inputKind),
            "allowCustom": .bool(allowCustom),
            "isSecret": .bool(isSecret)
        ]
        if isMultiField {
            meta["fields"] = .array(fields.map(\.wire))
        } else if let primary = primaryField {
            if !primary.placeholder.isEmpty { meta["placeholder"] = .string(primary.placeholder) }
            if !primary.description.isEmpty { meta["description"] = .string(primary.description) }
            if !primary.defaultValue.isNull { meta["default"] = primary.defaultValue }
            if let min = primary.minimum { meta["minimum"] = .number(min) }
            if let max = primary.maximum { meta["maximum"] = .number(max) }
            if let step = primary.step { meta["step"] = .number(step) }
            if !primary.unit.isEmpty { meta["unit"] = .string(primary.unit) }
            if !primary.format.isEmpty { meta["format"] = .string(primary.format) }
            if primary.multiline { meta["multiline"] = .bool(true) }
        }
        return meta
    }

    public init?(rpcID: JSON, params: JSON) {
        guard params["mode"].string == "form", !params["message"].string.isEmpty else { return nil }
        let requested = params["requestedSchema"]
        guard case .object(let properties) = requested["properties"], !properties.isEmpty, properties.count <= 32 else { return nil }
        let requiredKeys = Set(requested["required"].array.map(\.string))
        let orderedKeys: [String]
        let explicitOrder = requested["x-order"].array.map(\.string).filter { properties[$0] != nil }
        if !explicitOrder.isEmpty {
            let seen = Set(explicitOrder)
            orderedKeys = explicitOrder + properties.keys.filter { !seen.contains($0) }.sorted()
        } else if properties.count == 1, let only = properties.keys.first {
            orderedKeys = [only]
        } else {
            orderedKeys = properties.keys.sorted()
        }
        let parsed = orderedKeys.compactMap { key -> UserQuestionField? in
            guard let prop = properties[key] else { return nil }
            return UserQuestionField.parse(name: key, schema: prop, required: requiredKeys.contains(key))
        }
        guard parsed.count == orderedKeys.count else { return nil }
        self.rpcID = rpcID
        sessionID = params["sessionId"].string
        message = params["message"].string
        requestedSchema = requested
        fields = parsed
        if parsed.count == 1, parsed[0].name == "answer" {
            singleAnswerKey = "answer"
            schema = properties["answer"] ?? .null
        } else if parsed.count == 1 {
            singleAnswerKey = parsed[0].name
            schema = properties[parsed[0].name] ?? .null
        } else {
            singleAnswerKey = nil
            schema = requested
        }
    }

    public func acceptsAnswer(_ answer: JSON) -> Bool {
        if answer.isNull { return true }
        if isMultiField {
            guard case .object(let values) = answer,
                  let data = try? JSONEncoder().encode(answer), data.count <= 32_000 else { return false }
            let byName = Dictionary(uniqueKeysWithValues: fields.map { ($0.name, $0) })
            guard Set(values.keys).isSubset(of: Set(byName.keys)) else { return false }
            for field in fields {
                let raw = values[field.name] ?? .null
                if raw.isNull {
                    if field.required { return false }
                    continue
                }
                if !field.accepts(raw) { return false }
            }
            return true
        }
        guard let primary = primaryField else { return UserQuestionField.validText(answer) }
        return primary.accepts(answer)
    }

    public func normalizedAnswer(_ answer: JSON) -> JSON {
        if isMultiField, case .object(let values) = answer {
            var out: [String: JSON] = [:]
            for field in fields {
                guard let raw = values[field.name], !raw.isNull else { continue }
                out[field.name] = Self.coerce(raw, for: field)
            }
            return .object(out)
        }
        if let primary = primaryField { return Self.coerce(answer, for: primary) }
        return answer
    }

    private static func coerce(_ value: JSON, for field: UserQuestionField) -> JSON {
        if (field.kind == "number" || field.kind == "integer"), case .string(let text) = value,
           let parsed = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), parsed.isFinite {
            return .number(field.kind == "integer" ? parsed.rounded() : parsed)
        }
        if field.kind == "multi", case .string(let text) = value {
            return .array([.string(text)])
        }
        return value
    }

    public func result(answer: JSON?) -> JSON {
        guard let answer, !answer.isNull else { return .object(["action": .string("decline")]) }
        let normalized = normalizedAnswer(answer)
        if isMultiField, case .object = normalized {
            return .object(["action": .string("accept"), "content": normalized])
        }
        let key = singleAnswerKey ?? "answer"
        return .object(["action": .string("accept"), "content": .object([key: normalized])])
    }

    public static func displayAnswer(_ answer: JSON?, secret: Bool = false) -> String {
        guard let answer, !answer.isNull else { return "未回答" }
        if secret { return "••••••" }
        switch answer {
        case .string(let s): return s
        case .bool(let b): return b ? "是" : "否"
        case .number(let n):
            return n.rounded() == n ? String(Int64(n)) : String(n)
        case .array(let items):
            return items.map { displayAnswer($0) }.joined(separator: "、")
        case .object(let map):
            return map.keys.sorted().map { "\($0): \(displayAnswer(map[$0]))" }.joined(separator: "；")
        case .null:
            return "未回答"
        }
    }
}

public extension TranscriptItem {
    var isQuestion: Bool { kind == .tool && (toolName == "clarify" || title.hasPrefix("clarify-")) }
    var questionAnswers: [(question: String, answer: String)] {
        for block in content {
            let raw = block["type"].string == "content" ? block["content"]["text"].string : block["text"].string
            if let data = raw.data(using: .utf8), let result = try? JSONDecoder().decode(JSON.self, from: data), !result["responses"].array.isEmpty {
                return result["responses"].array.map { entry in
                    (entry["question"].string, UserQuestionRequest.displayAnswer(entry["user_response"]))
                }
            }
            // Pi ACP's polished completion is a structured Markdown report,
            // including on history replay. Parse only this tool's real report,
            // never prose or the model's suggested answers.
            guard isQuestion, raw.hasPrefix("clarify result\n") else { continue }
            var result: [(question: String, answer: String)] = []
            var prompt = "", values: [String] = [], collecting = false
            func finish() { if !prompt.isEmpty && !values.isEmpty { result.append((prompt, values.joined(separator: "、"))) } }
            for line in raw.components(separatedBy: .newlines) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("- **question:** ") {
                    finish(); prompt = String(trimmed.dropFirst("- **question:** ".count)); values = []; collecting = false
                } else if trimmed.hasPrefix("- **user_response:** ") {
                    let value = String(trimmed.dropFirst("- **user_response:** ".count))
                    if value.range(of: #"^\d+ items?$"#, options: .regularExpression) != nil { collecting = true }
                    else { values = [value == "null" || value == "None" ? "未回答" : value]; collecting = false }
                } else if trimmed.hasPrefix("- **") { collecting = false }
                else if collecting, let match = trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) { values.append(String(trimmed[match.upperBound...])) }
            }
            finish(); if !result.isEmpty { return result }
        }
        return []
    }
}

public enum QuestionToolsets {
    /// Preserve every configured toolset; only add the interactive question surface.
    public static func enabled(_ value: JSON) throws -> [String] {
        let current: [String]
        if value.isNull { current = ["pi-acp"] }
        else if case .array(let values) = value, values.allSatisfy({ !$0.string.isEmpty }) { current = values.map(\.string) }
        else if !value.string.isEmpty { current = [value.string] }
        else { throw RPCError("ACP 工具集配置格式无效，未覆盖原配置。") }
        return current.contains("clarify") || current.contains("pi-cli") ? current : current + ["clarify"]
    }
}

public enum QuestionBatch {
    /// Validate the whole form against the real tool input before allowing any
    /// subsequent ACP request to consume a previously confirmed answer.
    public static func confirmed(input: JSON, replies: [JSON], pending: String, pendingRequest: UserQuestionRequest? = nil) -> [String: JSON]? {
        let entries = input["questions"].array
        let prompts = entries.map { $0["question"].string }
        guard !prompts.isEmpty, prompts.count <= 50, prompts.count == replies.count,
              Set(prompts).count == prompts.count, prompts.contains(pending),
              prompts.allSatisfy({ !$0.isEmpty }), replies.map({ $0["question"].string }) == prompts else { return nil }
        var result: [String: JSON] = [:]
        for ((entry, prompt), reply) in zip(zip(entries, prompts), replies) {
            let answer = reply["answer"]
            let allowsFormObject = !entry["fields"].array.isEmpty || entry["inputKind"] == .string("form")
                || (prompt == pending && pendingRequest?.isMultiField == true)
            guard isValidBatchAnswer(answer, allowsObject: allowsFormObject) else { return nil }
            if prompt == pending, let pendingRequest, !pendingRequest.acceptsAnswer(answer) { return nil }
            result[prompt] = answer
        }
        return result
    }

    private static func isValidBatchAnswer(_ answer: JSON, allowsObject: Bool) -> Bool {
        switch answer {
        case .null, .bool:
            return true
        case .number(let n):
            return n.isFinite
        case .string(let value):
            return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 32_000 && !value.unicodeScalars.contains("\0")
        case .array(let values):
            return !values.isEmpty && values.count <= 100 && values.allSatisfy { item in
                if case .string(let value) = item { return !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= 32_000 && !value.unicodeScalars.contains("\0") }
                return false
            }
        case .object(let values):
            guard allowsObject, !values.isEmpty, values.count <= 32,
                  let data = try? JSONEncoder().encode(answer), data.count <= 32_000 else { return false }
            return values.values.allSatisfy { isValidBatchAnswer($0, allowsObject: false) }
        }
    }
}

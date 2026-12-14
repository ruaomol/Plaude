import Foundation

public enum JSON: Codable, Equatable, Sendable {
    case object([String: JSON]), array([JSON]), string(String), number(Double), bool(Bool), null

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Double.self) { self = .number(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: JSON].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .object(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .number(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        case .null: try c.encodeNil()
        }
    }
    public subscript(_ key: String) -> JSON { if case .object(let d) = self { return d[key] ?? .null }; return .null }
    public var string: String { if case .string(let s) = self { return s }; return "" }
    public var array: [JSON] { if case .array(let a) = self { return a }; return [] }
    public var integer: Int? { if case .number(let n) = self { return Int(n) }; return nil }
    public var isNull: Bool { self == .null }
    public var pretty: String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? String(data: encoder.encode(self), encoding: .utf8)) ?? ""
    }
}

/// Split raw bytes, never decoded strings: UTF-8 scalars can span pipe reads.
public struct RPCFramer {
    private var buffer = Data()
    public init() {}
    public mutating func append(_ data: Data) throws -> [JSON] {
        buffer.append(data)
        guard buffer.count <= 32 * 1024 * 1024 else { throw RPCError("ACP frame exceeds 32 MB") }
        var messages: [JSON] = []
        while let end = buffer.firstIndex(of: 10) {
            let line = Data(buffer[..<end]); buffer.removeSubrange(...end)
            if line.allSatisfy({ $0 == 13 || $0 == 32 || $0 == 9 }) { continue }
            messages.append(try JSONDecoder().decode(JSON.self, from: line))
        }
        return messages
    }
}

public struct RPCError: LocalizedError, Equatable {
    public static let modelResolutionMessage = "无法使用所选模型。请检查提供商地址、模型 ID 和 API 密钥后重试。"
    public static let providerBalanceMessage = "当前模型提供商余额或额度不足。请切换可用模型，或补足额度后重试。"

    /// Translate known provider failures without echoing response bodies, endpoints, or credentials.
    public static func piPromptFailure(_ explanation: String) -> Self {
        let detail = explanation.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        func status(_ value: Int) -> Bool {
            detail.hasPrefix("\(value):") || detail.hasPrefix("\(value) ") ||
                detail.hasPrefix("http \(value)") || detail.hasPrefix("status code \(value)")
        }
        func known(_ hints: String...) -> Bool { hints.contains { detail.contains($0) } }
        let code: String
        let message: String
        if status(402) || known("insufficient_balance_error", "insufficient_quota", "insufficient balance") {
            (code, message) = ("provider_balance", providerBalanceMessage)
        } else if status(401) || status(403) || known("authentication_error", "invalid_api_key", "no api key") {
            (code, message) = ("provider_auth", "当前模型提供商未授权。请检查该模型的登录或 API 密钥。")
        } else if status(429) || known("rate_limit_error", "rate_limit_exceeded") {
            (code, message) = ("provider_rate_limited", "当前模型请求太频繁。请稍后重试，或选择其他可用模型。")
        } else if known("model_not_found", "model does not exist") {
            (code, message) = ("model_resolution_failed", modelResolutionMessage)
        } else if [500, 502, 503, 504].contains(where: status) || known("service_unavailable", "overloaded_error") {
            (code, message) = ("provider_unavailable", "当前模型提供商暂时不可用。请稍后重试，或选择其他可用模型。")
        } else {
            (code, message) = ("pi_prompt_failed", "Pi 未能完成这次回复，请检查当前模型和网络后重试。")
        }
        return Self(message, data: .object(["code": .string(code)]))
    }

    public let message: String
    public let data: JSON
    public init(_ message: String, data: JSON = .null) { self.message = message;self.data=data }
    public var isModelResolutionFailure: Bool {
        data["code"].string == "model_resolution_failed" || data["details"].string == "model_resolution_failed"
    }
    public var errorDescription: String? { isModelResolutionFailure ? Self.modelResolutionMessage : message }
}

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
    public let message: String
    public let data: JSON
    public init(_ message: String, data: JSON = .null) { self.message = message;self.data=data }
    public var isModelResolutionFailure: Bool {
        data["code"].string == "model_resolution_failed" || data["details"].string == "model_resolution_failed"
    }
    public var errorDescription: String? { isModelResolutionFailure ? Self.modelResolutionMessage : message }
}

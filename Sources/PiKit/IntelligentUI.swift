import Foundation
import CryptoKit

/// The native half of the explicit assistant-fence protocol. A program is data,
/// never executable JavaScript or authority to invoke a Pi tool.
public enum IntelligentUI {
    public static let maximumProgramBytes = 96 * 1024
    public struct Block: Equatable, Sendable {
        public let index: Int
        public let program: String
        public let closed: Bool
        public var programID: String { SHA256.hash(data: Data(program.utf8)).map { String(format: "%02x", $0) }.joined() }
    }
    public static func blocks(in text: String) -> [Block] {
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        var result: [Block] = [], opening: (character: Character, count: Int, body: Int, interactive: Bool)?
        for (i, line) in lines.enumerated() {
            let spaces = line.prefix(while: { $0 == " " }).count
            guard spaces <= 3 else { continue }
            let trimmed = String(line.dropFirst(spaces))
            if let fence = opening {
                let run = trimmed.prefix(while: { $0 == fence.character }).count
                if run >= fence.count, trimmed.dropFirst(run).allSatisfy({ $0.isWhitespace }) {
                    if fence.interactive { result.append(Block(index: result.count, program: lines[fence.body..<i].joined(separator: "\n"), closed: true)) }
                    opening = nil
                }
            } else if let character = trimmed.first, character == "`" || character == "~" {
                let count = trimmed.prefix(while: { $0 == character }).count
                guard count >= 3 else { continue }
                let info = String(trimmed.dropFirst(count))
                guard !info.contains("`") else { continue }
                let language = info.trimmingCharacters(in: .whitespaces)
                opening = (character, count, i + 1, language == "openui" || language == "openui-lang")
            }
        }
        if let fence = opening, fence.interactive {
            result.append(Block(index: result.count, program: lines[fence.body...].joined(separator: "\n"), closed: false))
        }
        return result
    }
    public static func accepts(state: JSON) -> Bool {
        guard case .object = state, let bytes = try? JSONEncoder().encode(state), bytes.count <= 64 * 1024 else { return false }
        var nodes = 0
        func visit(_ value: JSON, depth: Int) -> Bool {
            nodes += 1
            guard nodes <= 4096, depth <= 12 else { return false }
            switch value {
            case .null, .bool: return true
            case .number(let n): return n.isFinite
            case .string(let s): return s.utf16.count <= 16384
            case .array(let values): return values.count <= 1024 && values.allSatisfy { visit($0, depth: depth + 1) }
            case .object(let values): return values.allSatisfy { key, value in
                key.utf16.count <= 160 && !["__proto__", "constructor", "prototype"].contains(key) && visit(value, depth: depth + 1)
            }
            }
        }
        return visit(state, depth: 0)
    }
}

public struct IntelligentUIRecord: Codable, Equatable, Sendable {
    public var programID: String
    public var state: JSON
    public init(programID: String, state: JSON) { self.programID = programID; self.state = state }
}

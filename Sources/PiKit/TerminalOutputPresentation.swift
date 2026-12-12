import Foundation

/// Removes the lightweight ACP/Markdown envelope around terminal output while
/// keeping command output itself literal, line-oriented text.
public enum TerminalOutputPresentation {
    public static func withoutControlSequences(_ source: String) -> String {
        let lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let cleaned = lines.replacingOccurrences(of: "\\x1B(?:\\][^\\x07\\x1B]*(?:\\x07|\\x1B\\\\)|\\[[0-?]*[ -/]*[@-~]|[@-_])",
                                                  with: "", options: .regularExpression)
        return String(cleaned.unicodeScalars.filter { $0 == "\n" || $0 == "\t" || !CharacterSet.controlCharacters.contains($0) })
    }

    public static func plainText(_ source: String) -> String {
        var lines = source.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n")
        while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        if let request = lines.firstIndex(where: { $0.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("request") == .orderedSame }),
           let response = lines.indices.dropFirst(request + 1).first(where: { lines[$0].trimmingCharacters(in: .whitespaces).caseInsensitiveCompare("response") == .orderedSame }) {
            lines = Array(lines[(response + 1)...])
            while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
        }
        if let first = lines.first {
            let heading = first.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "^#{1,6}\\s*", with: "", options: .regularExpression)
            if heading.caseInsensitiveCompare("terminal result") == .orderedSame {
                lines.removeFirst()
                while lines.first?.trimmingCharacters(in: .whitespaces).isEmpty == true { lines.removeFirst() }
            }
        }
        if lines.first?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true,
           lines.last?.trimmingCharacters(in: .whitespaces) == "```" {
            lines.removeFirst(); lines.removeLast()
        }
        lines = lines.map { line in
            line.replacingOccurrences(
                of: "^\\s*[-*]\\s+\\*\\*([^*]+):\\*\\*\\s*",
                with: "$1: ",
                options: .regularExpression
            )
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }
}

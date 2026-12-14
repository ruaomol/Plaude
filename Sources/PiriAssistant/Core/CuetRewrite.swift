import Foundation

/// Swift port of Atticus ui/ui.html diffWords and showDiff (MIT).
/// Keep spaces and grapheme clusters intact. Split CJK independently of whitespace.
enum CuetRewrite {
    enum Change: Equatable { case same, removed, added }
    struct Run: Equatable {
        let change: Change
        var text: String
    }

    static func changes(from source: String, to draft: String) -> [Run] {
        guard !source.isEmpty, !draft.isEmpty, source != draft,
              source.utf16.count <= 1500, draft.utf16.count <= 1500 else { return [] }
        func tokens(_ text: String) -> [String] {
            var result: [String] = []
            var previous = 0
            for character in text {
                let independent = character.unicodeScalars.contains {
                    $0.properties.isIdeographic || (0x3040...0x30FF).contains($0.value)
                }
                let group = character.isWhitespace ? 1 : !independent && (character.isLetter || character.isNumber) ? 2 : 0
                if group != 0 && previous == group { result[result.count - 1].append(character) }
                else { result.append(String(character)) }
                previous = group
            }
            return result
        }
        let x = tokens(source), y = tokens(draft)
        let n = x.count, m = y.count, width = m + 1
        var lengths = [UInt16](repeating: 0, count: (n + 1) * width)
        for i in (0..<n).reversed() {
            for j in (0..<m).reversed() {
                let k = i * width + j
                lengths[k] = x[i] == y[j] ? lengths[k + width + 1] + 1 : max(lengths[k + width], lengths[k + 1])
            }
        }
        var output: [Run] = []
        func push(_ change: Change, _ text: String) {
            if output.last?.change == change { output[output.count - 1].text += text }
            else { output.append(Run(change: change, text: text)) }
        }
        var i = 0, j = 0
        while i < n || j < m {
            let k = i * width + j
            if i < n, j < m, x[i] == y[j] {
                push(.same, x[i]); i += 1; j += 1
            } else if i < n && (j == m || lengths[k + width] >= lengths[k + 1]) {
                push(.removed, x[i]); i += 1
            } else {
                push(.added, y[j]); j += 1
            }
        }
        return output
    }
}

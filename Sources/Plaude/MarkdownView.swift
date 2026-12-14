import SwiftUI
import AppKit

struct MarkdownBlock: Identifiable {
    var id: Int
    var text: String
    var language: String?
}
private struct ProseRow: Identifiable {
    var id: Int
    var line: String
    var cells: [[String]]?
}

struct MarkdownView: View {
    var text: String
    var compact = false
    var streaming = false
    var document = false
    @EnvironmentObject private var preferences: InterfacePreferences
    private var bodySize: CGFloat { document ? 14 : preferences.bodySize }
    private var bodyFont: Font {
        if document { return Theme.sans(bodySize) }
        return Theme.conversation(bodySize, family: preferences.conversationFont)
    }
    private var blocks: [MarkdownBlock] {
        var result: [MarkdownBlock] = [], prose: [String] = [], code: [String] = []
        var language: String?
        func flushProse() {
            if !prose.isEmpty { result.append(.init(id: result.count, text: prose.joined(separator: "\n"))); prose = [] }
        }
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("```") {
                if let lang = language {
                    result.append(.init(id: result.count, text: code.joined(separator: "\n"), language: lang)); code = []; language = nil
                } else { flushProse(); language = String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces) }
            } else if language != nil { code.append(line) }
            else { prose.append(line) }
        }
        if let lang = language { result.append(.init(id: result.count, text: code.joined(separator: "\n"), language: lang)) }
        flushProse(); return result
    }
    var body: some View {
        Group {
            if document { LazyVStack(alignment: .leading, spacing: compact ? 10 : 16) { documentBlocks } }
            else { VStack(alignment: .leading, spacing: compact ? 10 : 16) { documentBlocks } }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private var documentBlocks: some View {
        ForEach(blocks) { block in
            if let language = block.language { CodeBlockView(text: block.text, language: language) }
            else { prose(block.text) }
        }
    }
    private func prose(_ text: String) -> some View {
        let rows = proseRows(text)
        return Group {
            if document {
                LazyVStack(alignment: .leading, spacing: compact ? 5 : 9) {
                    ForEach(rows) { row in proseRow(row) }
                }
            } else {
                VStack(alignment: .leading, spacing: compact ? 5 : 9) {
                    ForEach(rows) { row in proseRow(row) }
                }
            }
        }.font(compact ? Theme.sans(12) : bodyFont).lineSpacing(compact ? 3 : 5).plaudeSelectableText()
    }
    @ViewBuilder private func proseRow(_ row: ProseRow) -> some View {
        let line = row.line
        if let cells = row.cells { table(cells) }
        else if line.isEmpty { Color.clear.frame(height: compact ? 2 : 5) }
        else if line.hasPrefix("### ") { inline(String(line.dropFirst(4))).font(headingFont(compact ? 13 : bodySize, weight: .semibold)).padding(.top, 5) }
        else if line.hasPrefix("## ") { inline(String(line.dropFirst(3))).font(headingFont(compact ? 15 : bodySize + 4, weight: .semibold)).padding(.top, 8) }
        else if line.hasPrefix("# ") { inline(String(line.dropFirst(2))).font(headingFont(compact ? 20 : bodySize + 10, weight: .semibold)).padding(.top, 6) }
        else if line.hasPrefix("- ") || line.hasPrefix("* ") {
            HStack(alignment: .firstTextBaseline, spacing: 9) { Text("•").foregroundStyle(Theme.secondary); inline(String(line.dropFirst(2))) }.padding(.leading, 5)
        } else if line.hasPrefix("> ") {
            HStack(spacing: 12) { Rectangle().fill(Theme.border).frame(width: 2); inline(String(line.dropFirst(2))).foregroundStyle(Theme.secondary) }.padding(.vertical, 4)
        } else { inline(line) }
    }
    private func headingFont(_ size: CGFloat, weight: Font.Weight) -> Font {
        document ? Theme.sans(size, weight: weight) : Theme.conversation(size, family: preferences.conversationFont, weight: weight)
    }
    private func proseRows(_ text: String) -> [ProseRow] {
        let lines = text.components(separatedBy: "\n")
        var rows: [ProseRow] = [], index = 0
        while index < lines.count {
            let header = cells(lines[index])
            if index + 1 < lines.count, lines[index].contains("|"), header.count > 1 {
                let separator = cells(lines[index + 1])
                if separator.count == header.count, separator.allSatisfy({ $0.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil }) {
                    let start = index; var body = [header]; index += 2
                    while index < lines.count, !lines[index].isEmpty, lines[index].contains("|") {
                        let row = cells(lines[index]); body.append(Array((row + Array(repeating: "", count: header.count)).prefix(header.count))); index += 1
                    }
                    rows.append(.init(id: start, line: "", cells: body)); continue
                }
            }
            rows.append(.init(id: index, line: lines[index])); index += 1
        }
        return rows
    }
    private func cells(_ line: String) -> [String] {
        var result: [String] = [], cell = "", escaped = false, inCode = false
        var source = line.trimmingCharacters(in: .whitespaces)
        if source.first == "|" { source.removeFirst() }
        if source.last == "|", !source.hasSuffix("\\|") { source.removeLast() }
        for character in source {
            if escaped { cell.append(character); escaped = false }
            else if character == "\\" { escaped = true }
            else if character == "`" { inCode.toggle(); cell.append(character) }
            else if character == "|" && !inCode { result.append(cell.trimmingCharacters(in: .whitespaces)); cell = "" }
            else { cell.append(character) }
        }
        if escaped { cell.append("\\") }
        result.append(cell.trimmingCharacters(in: .whitespaces)); return result
    }
    private func table(_ rows: [[String]]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { row, values in
                if row > 0 { Rectangle().fill(Theme.border).frame(height: 0.5) }
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        inline(value).font(row == 0 ? Theme.sans(bodySize, weight: .semibold) : bodyFont)
                            .padding(.horizontal, 11).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.background(row == 0 ? Theme.hover.opacity(0.7) : .clear)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).stroke(Theme.border, lineWidth: 0.7))
    }
    private func inline(_ text: String) -> some View { StreamingInline(text: text, streaming: streaming) }
}

struct CodeBlockView: View {
    let text: String; let language: String
    @ViewState private var copied = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.isEmpty ? "Code" : language).font(Theme.sans( 10, weight: .medium))
                Spacer()
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string); copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
                } label: { Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc").font(Theme.sans( 10)) }.buttonStyle(MotionButtonStyle())
            }.foregroundStyle(Theme.secondary).padding(.horizontal, 13).padding(.vertical, 9).background(Theme.sidebar)
            ScrollView(.horizontal) { SelectableCode(text: text).padding(14).frame(maxWidth: .infinity, alignment: .leading) }
        }.background(Theme.surface.opacity(0.5), in: RoundedRectangle(cornerRadius: 9)).clipShape(RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border.opacity(0.7), lineWidth: 0.5))
    }
}
struct SelectableCode: View {
    let text: String
    private var highlighted: AttributedString {
        var value = AttributedString(text)
        let pattern = #"\"(?:\\.|[^\"\\])*\"|\b(?:true|false|null|True|False|None|import|from|as|def|class|return|if|else|for|in|echo|cat|ls|cd|mkdir|python3|npm|git)\b"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return value }
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let stringRange = Range(match.range, in: text),
                  let lower = AttributedString.Index(stringRange.lowerBound, within: value),
                  let upper = AttributedString.Index(stringRange.upperBound, within: value) else { continue }
            let range = lower..<upper
            let token = String(text[stringRange])
            if token.hasPrefix("\"") {
                let suffix = text[stringRange.upperBound...].drop(while: \.isWhitespace).first
                value[range].foregroundColor = suffix == ":" ? Color(hex: 0xb42318) : Color(hex: 0x16803c)
            } else {
                value[range].foregroundColor = Color(hex: 0xb45a27)
            }
        }
        return value
    }
    var body: some View { Text(highlighted).font(Theme.sans( 11, design: .monospaced)).plaudeSelectableText().lineSpacing(4).frame(maxWidth: .infinity, alignment: .leading) }
}

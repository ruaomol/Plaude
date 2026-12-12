import SwiftUI
import AppKit
import PiKit

/// A single continuous thought/tool rail per assistant turn, fed exclusively by real ACP events.
struct ActivityTimeline: View {
    let items: [TranscriptItem]
    let isActive: Bool
    @ViewState private var manuallyExpanded: Bool?
    @ViewState private var headerHovered = false
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    private var expanded: Bool { manuallyExpanded ?? false }
    private var summary: String {
        var labels: [String] = [], seen = Set<String>()
        let tools = items.filter { $0.kind == .tool && !$0.isQuestion }
        for tool in tools {
            let key = tool.isSkill ? "skill" : tool.toolName
            guard seen.insert(key).inserted else { continue }
            let count = tools.filter { key == "skill" ? $0.isSkill : $0.toolName == key }.count
            let label: String
            switch key {
            case "skill": label = count == 1 ? "Loaded a skill" : "Loaded \(count) skills"
            case "read_file": label = count == 1 ? "Read a file" : "Read \(count) files"
            case "write_file": label = count == 1 ? "Created a file" : "Created \(count) files"
            case "patch": label = count == 1 ? "Edited a file" : "Edited \(count) files"
            case "terminal": label = count == 1 ? "Ran a command" : "Ran \(count) commands"
            case "todo", "todo_list": label = "Updated tasks"
            case "web_search": label = "Searched the web"
            case "web_extract": label = "Read webpages"
            default: label = tool.friendlyToolName
            }
            labels.append(labels.isEmpty ? label : label.prefix(1).lowercased() + label.dropFirst())
        }
        return labels.isEmpty ? "思考过程" : labels.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { manuallyExpanded = !expanded } label: {
                HStack(spacing: 8) {
                    Text(summary).font(Theme.sans(14)).tracking(-0.15).lineLimit(1)
                    CDSIcon(symbol: "CaretDown", size: 12).rotationEffect(.degrees(expanded ? 0 : -90)).opacity(headerHovered ? 1 : 0)
                    Spacer(minLength: 0)
                }.foregroundStyle(Theme.quiet).padding(.vertical, 4).contentShape(Rectangle())
            }.buttonStyle(MotionButtonStyle()).onHover { headerHovered = $0 }.accessibilityLabel((expanded ? "收起" : "展开") + summary)
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        ActivityRailRow(item: item, isLast: index == items.count - 1, isActive: isActive)

                    }
                }.transition(.opacity).clipped()
            }
        }.clipped().padding(.top, 4).padding(.bottom, 3)
            .animation(reduceMotion ? nil : TimelineMotion.expand, value: expanded)
    }
}

struct ActivityRailRow: View {
    let item: TranscriptItem
    let isLast: Bool
    let isActive: Bool
    @ViewState private var details = false
    @ViewState private var hovered = false
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 0) {
                CDSIcon(symbol: icon, size: 20)
                    .foregroundStyle(item.status == "failed" ? Theme.clay : Theme.quiet).frame(width: 20, height: 24)
                Rectangle().fill(isLast ? .clear : Theme.rail).frame(width: 1).frame(maxHeight: .infinity)
            }.frame(width: 20)
            VStack(alignment: .leading, spacing: 8) {
                if item.kind == .thought || item.kind == .assistant {
                    TimelineThoughtText(text: item.text, streaming: isActive && isLast)
                } else if item.kind == .tool {
                    Button { withAnimation(reduceMotion ? nil : TimelineMotion.expand) { details.toggle() } } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 7) {
                            Group {
                                if item.isToolPending && isActive { ThinkingShimmer(text: label) }
                                else { Text(label).foregroundStyle(item.status == "failed" ? Theme.clay : Theme.secondary) }
                            }.font(Theme.sans(14)).tracking(-0.15).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 3)
                            if item.status == "failed" { Text("Failed").font(Theme.sans( 10)).foregroundStyle(Theme.clay) }
                            CDSIcon(symbol: "CaretRight", size: 12).rotationEffect(.degrees(details ? 90 : 0)).foregroundStyle(Theme.quiet).opacity(hovered || details ? 1 : 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(MotionButtonStyle())
                    if details { ToolExecutionDetails(item: item).transition(.opacity).clipped() }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 3).padding(.bottom, isLast ? 2 : 16)
        }.fixedSize(horizontal: false, vertical: true).onHover { hovered = $0 }.animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: hovered)
    }
    private var label: String { item.friendlyToolName + (item.toolSubject.isEmpty ? "" : " · " + item.toolSubject) }
    private var icon: String {
        if item.kind == .thought { return "thought-chain-extended-start" }
        if item.kind == .assistant { return "thought-chain-direct" }
        if item.isSkill { return "thought-chain-step" }
        switch item.toolName {
        case "terminal", "process", "execute_code": return "terminal"
        case "read_file": return ["html", "htm", "py", "js", "ts", "swift", "json", "sh"].contains(URL(fileURLWithPath: item.toolFilePath).pathExtension) ? "Code" : "File"
        case "write_file", "patch": return "thought-chain-write-preview"
        case "search_files": return "magnifyingglass"
        case "web_search", "web_extract", "browser_navigate": return "thought-chain-web-search"
        case "todo", "todo_list": return "checklist"
        case "delegate_task": return "person.2"
        default: return "thought-chain-step"
        }
    }
}

struct ToolExecutionDetails: View {
    @EnvironmentObject var store: AppStore
    let item: TranscriptItem
    @ViewState private var showInput = false
    private var isTerminal: Bool { ["terminal", "process"].contains(item.toolName) }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !item.toolFilePath.isEmpty {
                HStack(spacing: 10) {
                    CDSIcon(symbol: item.isSkill ? "book.closed" : "doc.text", size: 20).foregroundStyle(Theme.secondary)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(URL(fileURLWithPath: item.toolFilePath).lastPathComponent).font(Theme.sans( 12, weight: .medium)).lineLimit(1)
                        Text(item.toolFilePath).font(Theme.sans( 10)).foregroundStyle(Theme.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer()
                    if let file = LocalArtifact(url: item.toolFilePath.hasPrefix("/") ? URL(fileURLWithPath: item.toolFilePath) : URL(fileURLWithPath: store.workspace).appendingPathComponent(item.toolFilePath)) {
                        IconButton(icon: "arrow.up.forward.square", label: "Preview file") { store.previewFile = file }
                    }
                }.padding(12).background(Theme.surface, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Theme.border, lineWidth: 0.6))
            }
            if isTerminal {
                TerminalResultDetails(item: item)
            } else if item.toolName == "execute_code" {
                CodeExecutionDetails(item: item)
            } else if ["todo", "todo_list"].contains(item.toolName) {
                StructuredToolExchange(item: item)
            } else {
                ForEach(Array(item.content.enumerated()), id: \.offset) { _, block in
                    if block["type"].string == "diff" {
                        DiffContent(old: block["oldText"].string, new: block["newText"].string)
                    } else if block["type"].string == "content", block["content"]["type"].string == "text" {
                        MarkdownView(text: block["content"]["text"].string, compact: true)
                    } else { SelectableCode(text: block.pretty) }
                }
            }
            if !item.input.isNull && !isTerminal && item.toolName != "execute_code" && !["todo", "todo_list"].contains(item.toolName) {
                DisclosureGroup("Input", isExpanded: $showInput) { SelectableCode(text: item.input.pretty).padding(.top, 6) }
                    .font(Theme.sans( 10)).tint(Theme.secondary)
            }
        }.padding(.vertical, 6).foregroundStyle(Theme.text)
    }
}

private struct DiffContent: View {
    let old: String; let new: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if !old.isEmpty { Text("Before").font(Theme.sans( 10, weight: .medium)).foregroundStyle(Theme.secondary); SelectableCode(text: old).padding(8).background(Color.red.opacity(0.06)) }
            Text("After").font(Theme.sans( 10, weight: .medium)).foregroundStyle(Theme.secondary)
            SelectableCode(text: new).padding(8).background(Theme.success.opacity(0.07))
        }
    }
}

private struct StructuredToolExchange: View {
    let item: TranscriptItem
    private var response: String {
        let parts = item.content.compactMap { block -> String? in
            let content = block["type"].string == "content" ? block["content"] : block
            return content["type"].string == "text" ? content["text"].string : nil
        }
        return TerminalOutputPresentation.plainText(parts.joined(separator: "\n\n"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !item.input.isNull {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Request").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.secondary)
                    MarkdownView(text: "```json\n\(item.input.pretty)\n```", compact: true)
                }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Response").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.secondary)
                Text(response.isEmpty ? (item.isToolPending ? "Running…" : "Completed") : response).font(Theme.sans(12)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
        }
    }
}

private struct CodeExecutionDetails: View {
    let item: TranscriptItem
    private var code: String { [item.input["code"].string, item.input["command"].string].first { !$0.isEmpty } ?? "" }
    private var result: String {
        let parts = item.content.compactMap { block -> String? in
            let content = block["type"].string == "content" ? block["content"] : block
            return content["type"].string == "text" ? content["text"].string : nil
        }
        return TerminalOutputPresentation.plainText(parts.joined(separator: "\n\n"))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !code.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Code").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.secondary)
                    MarkdownView(text: "```python\n\(code)\n```", compact: true)
                }.padding(11).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Result").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.secondary)
                ScrollView([.vertical, .horizontal]) { Text(result.isEmpty ? (item.isToolPending ? "Running…" : "Completed") : result).font(Theme.sans(12)).lineSpacing(3).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.frame(maxHeight: 260)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
        }
    }
}

private struct TerminalResultDetails: View {
    let item: TranscriptItem
    private var output: String {
        let parts = item.content.compactMap { block -> String? in
            let content = block["type"].string == "content" ? block["content"] : block
            return content["type"].string == "text" ? content["text"].string : nil
        }
        if !parts.isEmpty { return TerminalOutputPresentation.plainText(parts.joined(separator: "\n\n")) }
        return item.input["output"].string.isEmpty ? "" : TerminalOutputPresentation.plainText(item.input["output"].string)
    }
    private var command: String {
        [item.input["command"].string, item.input["code"].string].first { !$0.isEmpty } ?? ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !command.isEmpty {
                    MarkdownView(text: "```bash\n$ \(command)\n```", compact: true)
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("terminal result")
                    .font(Theme.sans(10, weight: .medium))
                    .foregroundStyle(Theme.secondary)
                if output.isEmpty {
                    Text(item.isToolPending ? "Running…" : "Completed")
                        .font(Theme.sans(11))
                        .foregroundStyle(Theme.quiet)
                } else {
                    ScrollView([.vertical, .horizontal]) {
                        Text(output)
                            .font(Theme.sans(11, design: .monospaced))
                            .lineSpacing(3)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 230)
                }
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
        }
    }
}

import SwiftUI
import AppKit
import PiKit

struct SkillDetailView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Namespace private var tabSelection
    let skill: SkillRecord
    var back: () -> Void
    @ViewState private var tab = "概览"
    @ViewState private var nodes: [SkillFileNode] = []
    @ViewState private var count = 0
    @ViewState private var selectedFile: URL?
    @ViewState private var text: String?
    @ViewState private var source = false
    @ViewState private var overview = ""
    private func ui(_ key:String)->String { InterfaceLanguage.text(key,locale:store.interfaceLocale) }
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Button(action: back) { CDSLabel(title: "Skills", symbol: "ArrowLeft", size: 18).font(Theme.sans(14)) }.buttonStyle(MotionButtonStyle())
                Spacer()
                Button {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(skill.folder.path, forType: .string)
                } label: { CDSLabel(title: "复制路径", symbol: "Link", size: 16).font(Theme.sans(13)) }.buttonStyle(MotionButtonStyle())
            }
            HStack(spacing: 16) {
                CatalogSkillArtwork(name: skill.name, size: 48)
                VStack(alignment: .leading, spacing: 5) {
                    Text(skill.name).font(Theme.sans(17, weight: .semibold))
                    Text(InterfaceLanguage.format("来自 %@",locale:store.interfaceLocale,skill.author)+(skill.version.isEmpty ? "":" · "+skill.version))
                        .font(Theme.sans(13)).foregroundStyle(Theme.quiet)
                }
                Spacer(minLength: 8)
                Button {
                    if let identifier = skill.identifier { store.cliRequest = .init(title: "添加 \(skill.name)", arguments: ["skills", "install", identifier]) }
                    else { NSWorkspace.shared.open(skill.folder) }
                } label: {
                    Text(ui(skill.identifier == nil ? "打开文件夹":"添加")).font(Theme.sans(14)).foregroundStyle(Theme.canvas)
                        .padding(.horizontal, 12).frame(height: 32).background(Theme.text, in: RoundedRectangle(cornerRadius: 8))
                }.buttonStyle(MotionButtonStyle())
            }
            HStack(spacing: 0) {
                detailTab("概览", count: nil)
                detailTab("内容", count: count > 0 ? count : nil)
                detailTab("Skills", count: 1)
                Spacer()
            }.overlay(alignment: .bottom) { Rectangle().fill(Theme.border).frame(height: 0.5) }
            ZStack(alignment: .topLeading) {
                detailContent.id(tab)
                    .modifier(SelectionPageInteraction(selection: $tab, destination: tab))
                    .transition(AppMotion.detail(reduced: reduced))
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).clipped()
                .animation(reduced ? nil : AppMotion.layout, value: tab)
        }.padding(.horizontal, 40).padding(.top, 24).padding(.bottom, 24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .task(id: skill.id) {
                let root = skill.folder
                let files = await Task.detached { SkillFileNode.load(root) }.value
                nodes = files; count = files.reduce(0) { $0 + $1.fileCount }; selectedFile = skill.url
                if let file = LocalArtifact(url: skill.url), let contents = await FileTextContents.read(file) { overview = SkillRecord.body(contents.text) }
            }
            .task(id: selectedFile) {
                text = nil
                if let selectedFile, let file = LocalArtifact(url: selectedFile) { text = await FileTextContents.read(file)?.text }
            }
    }
    private var detailContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            if tab == "概览" {
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        if !skill.description.isEmpty { Text(skill.description).font(Theme.sans(15)).lineSpacing(6) }
                        MarkdownView(text: overview, document: true)
                    }.padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if tab == "内容" {
                HStack {
                    Text(skill.name + (skill.version.isEmpty ? "" : " " + skill.version) + " · "+ui("当前版本")).font(Theme.sans(13))
                        .padding(.horizontal, 10).padding(.vertical, 8).overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.7))
                    Spacer()
                    IconButton(icon: "Download", label: "导出技能文件夹") { exportFolder() }
                }
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(nodes) { node in SkillTreeRow(node: node, selection: $selectedFile) }
                        }.padding(10)
                    }.frame(width: 220)
                    Rectangle().fill(Theme.border).frame(width: 0.5)
                    VStack(spacing: 0) {
                        HStack(spacing: 8) {
                            Text(selectedFile.map { "/" + $0.path.replacingOccurrences(of: skill.folder.path + "/", with: "") } ?? "")
                                .font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.quiet).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            HStack(spacing: 0) { previewButton("Eye", selected: !source) { source = false }; previewButton("Code", selected: source) { source = true } }
                                .padding(2).background(Theme.hover.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                        }.padding(.horizontal, 16).frame(height: 40)
                        if let text {
                            if source { CodeSourceView(text: text, language: selectedFile?.pathExtension ?? "") }
                            else if ["md", "markdown"].contains(selectedFile?.pathExtension.lowercased() ?? "") {
                                ScrollView { MarkdownView(text: SkillRecord.body(text), document: true).padding(24).frame(maxWidth: .infinity, alignment: .leading) }
                            } else { CodeSourceView(text: text, language: selectedFile?.pathExtension ?? "") }
                        } else if let selectedFile { SystemFilePreview(url: selectedFile) }
                        else { Spacer() }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.surface)
                }.clipShape(RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.7))
            } else {
                Button { selectedFile = skill.url; tab = "内容" } label: {
                    HStack(spacing: 14) {
                        CatalogSkillArtwork(name: skill.name, size: 40)
                        VStack(alignment: .leading, spacing: 5) { Text(skill.name).font(Theme.sans(15, weight: .medium)); Text(skill.description).font(Theme.sans(13)).foregroundStyle(Theme.quiet).lineLimit(2) }
                        Spacer(); CDSIcon(symbol: "CaretRight", size: 16)
                    }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.5))
                }.buttonStyle(MotionButtonStyle())
                Spacer()
            }
        }
    }
    private func detailTab(_ name: String, count: Int?) -> some View {
        Button { tab = name } label: {
            HStack(spacing: 4) {
                Text(ui(name)).font(Theme.sans(14, weight: tab == name ? .medium : .regular))
                if let count { Text("· \(count)").font(Theme.sans(13)).foregroundStyle(Theme.quiet) }
            }.foregroundStyle(tab == name ? Theme.text : Theme.quiet).padding(.horizontal, 12).frame(height: 36)
                .overlay(alignment: .bottom) { if tab == name { Rectangle().fill(Theme.text).frame(height: 2).matchedGeometryEffect(id: "detail-tab", in: tabSelection) } }
        }.buttonStyle(MotionButtonStyle()).animation(reduced ? nil : AppMotion.layout, value: tab)
    }
    private func previewButton(_ icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { CDSIcon(symbol: icon, size: 18).frame(width: 25, height: 25).background(selected ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 6)) }
            .buttonStyle(MotionButtonStyle()).foregroundStyle(selected ? Theme.text : Theme.quiet).accessibilityLabel(ui(icon == "Eye" ? "预览":"源代码"))
    }
    private func exportFolder() {
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.canCreateDirectories = true; panel.prompt=ui("导出")
        if panel.runModal() == .OK, let directory = panel.url {
            let destination = directory.appendingPathComponent(skill.folder.lastPathComponent)
            do { try FileManager.default.copyItem(at: skill.folder, to: destination) } catch { NSAlert(error: error).runModal() }
        }
    }
}

private struct SkillFileNode: Identifiable, Sendable {
    let url: URL
    let children: [SkillFileNode]?
    var id: String { url.path }
    var fileCount: Int { children?.reduce(0) { $0 + $1.fileCount } ?? 1 }
    static func load(_ root: URL, depth: Int = 0) -> [SkillFileNode] {
        guard depth < 8 else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey])) ?? []
        return files.filter { ![".git", "__pycache__", ".DS_Store", "node_modules", ".venv"].contains($0.lastPathComponent) }.prefix(500).compactMap { url in
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]), values.isSymbolicLink != true else { return nil }
            return SkillFileNode(url: url, children: values.isDirectory == true ? load(url, depth: depth + 1) : nil)
        }.sorted {
            if ($0.children != nil) != ($1.children != nil) { return $0.children != nil }
            return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending
        }
    }
}
private struct SkillTreeRow: View {
    let node: SkillFileNode
    @Binding var selection: URL?
    @ViewState private var expanded = true
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                if node.children != nil { expanded.toggle() } else { selection = node.url }
            } label: {
                HStack(spacing: 8) {
                    if node.children != nil { CDSIcon(symbol: "Folder", size: 16).foregroundStyle(Theme.quiet) }
                    Text(node.url.lastPathComponent).font(Theme.sans(13)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if node.children != nil { CDSIcon(symbol: "CaretDown", size: 12).rotationEffect(.degrees(expanded ? 0 : -90)) }
                }.padding(.horizontal, 8).frame(height: 32).contentShape(Rectangle())
                    .background(selection == node.url ? Theme.hover : .clear, in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(MotionButtonStyle()).foregroundStyle(Theme.secondary)
            if expanded, let children = node.children {
                ForEach(children) { child in SkillTreeRow(node: child, selection: $selection).padding(.leading, 16) }
            }
        }
    }
}

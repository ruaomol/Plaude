import SwiftUI
import AppKit
import PiKit

struct ProjectCreationSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.plaudeWindowSize) private var windowSize
    @ViewState private var creating = false
    @ViewState private var name = ""
    @ViewState private var instructions = ""
    @ViewState private var files: [URL] = []
    @ViewState private var parent = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser
    @ViewState private var error: String?
    @ViewState private var saving = false
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text(creating ? "创建新项目" : "新建项目").font(Theme.serif(24))
                Spacer(); IconButton(icon: "X", label: "关闭新建项目") { dismiss() }.disabled(saving)
            }
            if creating { ScrollView { form }.frame(maxHeight: min(490, windowSize.height - 160)) }
            else {
                Text("为持续进行的工作留一个地方。文件和项目说明保存在您的电脑上。")
                    .font(Theme.sans(14)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                choice("从零开始", detail: "创建一个新文件夹，添加项目说明和文件。", icon: "Add") { creating = true }
                choice("使用已有文件夹", detail: "选择您已经在使用的工作文件夹。", icon: "Folder") {
                    if store.chooseWorkspace() { store.page = .conversation; dismiss() }
                }
            }
        }.padding(24).frame(width: min(520, windowSize.width - 64))
            .background(Theme.surface).foregroundStyle(Theme.text)
            .interactiveDismissDisabled(saving)
            .onExitCommand { if !saving { dismiss() } }
    }
    private var form: some View {
        VStack(alignment: .leading, spacing: 16) {
            field("名称") { TextField("项目名称", text: $name).textFieldStyle(.roundedBorder) }
            field("项目说明") {
                TextEditor(text: $instructions).font(Theme.sans(14)).frame(height: 75)
                    .padding(6).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.6))
                Text("可选。保存在项目的 AGENTS.md 中，Pi 在这个文件夹工作时会读取。")
                    .font(Theme.sans(11)).foregroundStyle(Theme.quiet)
            }
            field("添加文件") {
                ForEach(files, id: \.path) { file in
                    HStack { Text(file.lastPathComponent).lineLimit(1); Spacer(); IconButton(icon: "X", label: "移除 \(file.lastPathComponent)") { files.removeAll { $0 == file } } }.font(Theme.sans(12))
                }
                Button("选择文件…") {
                    let panel = NSOpenPanel(); panel.canChooseDirectories = false; panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { for url in panel.urls where !files.contains(url) { files.append(url) } }
                }.buttonStyle(OriginalLibraryButtonStyle())
            }
            field("存储位置") {
                HStack {
                    Text(parent.path).font(Theme.sans(12)).foregroundStyle(Theme.secondary).lineLimit(2).truncationMode(.middle)
                    Spacer(); Button("更改…") {
                        let panel = NSOpenPanel(); panel.canChooseDirectories = true; panel.canChooseFiles = false; panel.directoryURL = parent
                        if panel.runModal() == .OK, let url = panel.url { parent = url }
                    }.buttonStyle(OriginalLibraryButtonStyle())
                }
            }
            if let error { Text(error).font(Theme.sans(12)).foregroundStyle(Theme.clay).textSelection(.enabled) }
            HStack {
                Button("返回") { creating = false; error = nil }.buttonStyle(OriginalLibraryButtonStyle())
                Spacer()
                Button(saving ? "正在创建…" : "创建") { create() }
                    .buttonStyle(OriginalLibraryButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || saving || store.busy)
            }
        }.disabled(saving)
    }
    private func create() {
        guard !saving, !store.busy else { return }
        saving = true; error = nil
        let name = name, parent = parent, instructions = instructions, files = files
        Task { @MainActor in
            do {
                let folder = try await Task.detached { try ProjectFolderCreation.create(name: name, parent: parent, instructions: instructions, files: files) }.value
                store.useWorkspace(folder.path); store.page = .conversation; dismiss()
            } catch { self.error = error.localizedDescription }
            saving = false
        }
    }
    private func choice(_ title: String, detail: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                CDSIcon(symbol: icon, size: 23).frame(width: 28)
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).font(Theme.sans(15, weight: .medium))
                    Text(detail).font(Theme.sans(13)).foregroundStyle(Theme.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(18).background(Theme.canvas, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 0.7))
        }.buttonStyle(MotionButtonStyle()).disabled(store.busy)
    }
    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(label).font(Theme.sans(13, weight: .medium)); content() }
    }
}

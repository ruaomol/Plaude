import SwiftUI
import AppKit
import Darwin
import PiKit

struct FileTextContents: Sendable {
    let text: String
    var lineCount: Int {
        guard !text.isEmpty else { return 0 }
        return text.utf8.reduce(0) { $1 == 10 ? $0 + 1 : $0 } + (text.hasSuffix("\n") ? 0 : 1)
    }
    static func read(_ file: LocalArtifact) async -> FileTextContents? {
        guard file.isText, file.byteCount <= 2 * 1024 * 1024 else { return nil }
        return await Task.detached(priority: .userInitiated) {
            // Limit the opened descriptor, not only the earlier card metadata.
            let descriptor = open(file.url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
            defer { try? handle.close() }
            var status = stat()
            let limit = 2 * 1024 * 1024
            guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG,
                  status.st_size <= limit else { return nil }
            do {
                let data = try handle.read(upToCount: limit + 1) ?? Data()
                guard data.count <= limit, let string = String(data: data, encoding: .utf8) else { return nil }
                return FileTextContents(text: string.hasPrefix("\u{feff}") ? String(string.dropFirst()) : string)
            } catch { return nil }
        }.value
    }
}

/// An uploaded file opens the original-style document dialog; generated files use the side pane.
struct AttachmentPreview: View {
    @EnvironmentObject var store: AppStore
    let file: LocalArtifact
    @ViewState private var contents: FileTextContents?
    @ViewState private var loaded = false
    @ViewState private var source = false
    @ViewState private var loadedRevision = ""
    private var current: FileTextContents? { loadedRevision == file.revision ? contents : nil }
    private var size: String {
        file.byteCount < 1024 ? "\(file.byteCount) B" : String(format: "%.2f KB", Double(file.byteCount) / 1024)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                Text(file.name).font(Theme.sans(22, weight: .semibold)).lineLimit(2).truncationMode(.middle)
                Spacer(minLength: 16)
                IconButton(icon: "X", label: "关闭文件预览") { store.attachmentPreview = nil }
            }
            HStack(spacing: 6) {
                Text(size)
                if let current {
                    Text("•"); Text("\(current.lineCount) 行")
                    if !file.isMarkdown { Text("•"); Text("格式可能与原始来源不一致") }
                }
                Spacer()
                if file.isMarkdown, current != nil {
                    SettingsSegments(selection: Binding(get: { source ? "source" : "preview" },
                                                        set: { source = $0 == "source" }),
                                     options: [.init(value: "preview", title: "预览"),
                                               .init(value: "source", title: "源代码")])
                    Button("复制文件内容") {
                        guard let current else { return }
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(current.text, forType: .string)
                    }.buttonStyle(ReferenceButtonStyle())
                }
            }.font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(.top, 6).padding(.bottom, 24)
            Group {
                if let current {
                    if file.isMarkdown && !source { MarkdownDocumentReader(text: current.text) }
                    else { RawAttachmentText(text: current.text) }
                }
                else if !loaded || loadedRevision != file.revision { ProgressView().controlSize(.small) }
                else if !file.isText { SystemFilePreview(url: file.url) }
                else {
                    VStack(spacing: 12) {
                        if file.isMarkdown {
                            Text(InterfaceLanguage.text(file.byteCount > 2 * 1024 * 1024
                                 ? "Markdown 超过 2 MB，无法预览。" : "无法读取文件。"))
                                .font(Theme.sans(14)).foregroundStyle(Theme.quiet)
                            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                        } else {
                            Text("无法在这里读取此文件。请使用默认应用打开。").font(Theme.sans(14)).foregroundStyle(Theme.quiet)
                            Button("打开文件") { NSWorkspace.shared.open(file.url) }
                        }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Theme.canvas, in: RoundedRectangle(cornerRadius: 12))
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.border, lineWidth: 0.5))
        }.padding(24).background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
            .task(id: file.revision) {
                let revision = file.revision
                loadedRevision = revision; loaded = false; contents = nil; source = false
                let result = await FileTextContents.read(file)
                guard !Task.isCancelled, loadedRevision == revision else { return }
                contents = result; loaded = true
            }
            .onExitCommand { store.attachmentPreview = nil }
            .accessibilityElement(children: .contain).accessibilityLabel(file.name)
    }
}

private struct RawAttachmentText: NSViewRepresentable {
    let text: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        let view = NSTextView(); view.isEditable = false; view.isSelectable = true; view.isRichText = false
        view.drawsBackground = false; view.textContainerInset = NSSize(width: 12, height: 12)
        view.isVerticallyResizable = true; view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]; view.textContainer?.widthTracksTextView = true
        view.textContainer?.lineFragmentPadding = 0
        scroll.documentView = view
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView else { return }
        if view.string != text {
            let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 5
            view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor(Theme.text), .paragraphStyle: paragraph
            ]))
        }
    }
}

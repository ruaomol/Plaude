import SwiftUI
import AppKit
import QuickLookUI
import QuickLookThumbnailing
import UniformTypeIdentifiers
import WebKit
import PiKit

extension LocalArtifact {
    var isImage: Bool { UTType(filenameExtension: fileExtension)?.conforms(to: .image) == true }
    var typeName: String {
        let key:String
        switch fileExtension {
        case "md", "markdown": key="Markdown document"
        case "html", "htm": key="Web page"
        case "pdf": key="PDF document"
        case "docx", "doc": key="Word document"
        case "xlsx", "xls", "csv": key="Spreadsheet"
        case "pptx", "ppt": key="Presentation"
        default: key=UTType(filenameExtension:fileExtension)?.localizedDescription ?? "File"
        }
        return InterfaceLanguage.text(key)
    }
    var sizeLabel:String { ByteCountFormatStyle(style:.file).locale(Locale(identifier:InterfaceLanguage.current)).format(Int64(byteCount)) }
    var presentationTitle: String {
        guard ["html", "htm"].contains(fileExtension) else { return name }
        let title = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
        return title.prefix(1).uppercased() + title.dropFirst()
    }
    var isText: Bool {
        ["md", "markdown", "txt", "html", "htm", "swift", "py", "js", "ts", "tsx", "jsx", "css", "json", "yaml", "yml", "toml", "xml", "sh", "rs", "go", "sql", "csv", "log"].contains(fileExtension)
        || UTType(filenameExtension: fileExtension)?.conforms(to: .text) == true
    }
    func saveCopy() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = name
        if panel.runModal() == .OK, let target = panel.url, target.standardizedFileURL != url.standardizedFileURL {
            do { try Data(contentsOf: url).write(to: target, options: .atomic) }
            catch { NSAlert(error: error).runModal() }
        }
    }
}

struct FileThumbnail: View {
    let file: LocalArtifact
    @ViewState private var thumbnail: NSImage?
    var body: some View {
        Group {
            if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() }
            else { Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().scaledToFit().padding(22) }
        }.task(id: file.revision) {
            let request = QLThumbnailGenerator.Request(fileAt: file.url, size: CGSize(width: 240, height: 240), scale: 2, representationTypes: .all)
            thumbnail = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
    }
}

struct DeliverableCard: View {
    @EnvironmentObject var store: AppStore
    let file: LocalArtifact
    @ViewState private var hovered = false
    var body: some View {
        HStack(spacing: 16) {
            DocumentMiniature(file: file).frame(width: 54, height: 76)
                .background(Theme.surface, in: UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
                .overlay(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).stroke(Theme.border, lineWidth: 0.5))
                .rotationEffect(.degrees(hovered ? -4 : 0), anchor: .bottom)
                .offset(y: 14).frame(width: 62)
            VStack(alignment: .leading, spacing: 4) {
                Text(file.presentationTitle).font(Theme.sans(14)).foregroundStyle(Theme.text).lineLimit(1).truncationMode(.middle)
                Text(["html", "htm"].contains(file.fileExtension) ? "Code · HTML" : file.typeName).font(Theme.sans(12)).foregroundStyle(Theme.quiet).lineLimit(1)
            }.padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
            FileOpenActions(file: file)
        }.padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 68, maxHeight: 68)
            .background(Theme.surface.opacity(hovered ? 1 : 0.5))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.quiet.opacity(0.35), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.04), radius: 1, y: 1)
            .contentShape(RoundedRectangle(cornerRadius: 12)).onTapGesture { store.previewFile = file }
            .onHover { hovered = $0 }.animation(.easeOut(duration: 0.3), value: hovered)
            .accessibilityElement(children: .contain).accessibilityLabel(file.name)
            .accessibilityAction(named: "打开预览") { store.previewFile = file }
            .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
            .contextMenu {
                Button("打开预览") { store.previewFile = file }
                Button("另存为…") { file.saveCopy() }
                Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
            }
    }
}

struct DocumentMiniature: View {
    let file: LocalArtifact
    @ViewState private var text: String?
    var body: some View {
        Group {
            if ["html", "htm"].contains(file.fileExtension) {
                ZStack { Color(hex: 0xfaf0f4); CDSIcon(symbol: "Globe", size: 20).foregroundStyle(Color(hex: 0x8c3354)) }
            } else if let text {
                Text(text).font(.system(size: 5, design: .monospaced)).lineSpacing(0).foregroundStyle(Theme.quiet)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(8)
            } else { FileThumbnail(file: file) }
        }.clipped().task(id: file.revision) {
            if file.isText, let handle = try? FileHandle(forReadingFrom: file.url) {
                defer { try? handle.close() }
                if let data = try? handle.read(upToCount: 8192) { text = String(decoding: data, as: UTF8.self) }
            }
        }
    }
}

/// Original split open control; Markdown defaults to the built-in reading surface.
struct FileOpenActions: View {
    @EnvironmentObject private var store: AppStore
    let file: LocalArtifact
    var insidePreview = false
    private var opensReader: Bool { file.isMarkdown && !insidePreview }
    private var application: URL? { NSWorkspace.shared.urlForApplication(toOpen: file.url) }
    private var applicationName: String { application.map { $0.deletingPathExtension().lastPathComponent } ?? "默认应用" }
    var body: some View {
        HStack(spacing: 0) {
            Button {
                if opensReader { store.presentAttachment(file) }
                else { NSWorkspace.shared.open(file.url) }
            } label: {
                HStack(spacing: 7) {
                    if opensReader { CDSIcon(symbol: "Eye", size: 16) }
                    else if let application { Image(nsImage: NSWorkspace.shared.icon(forFile: application.path)).resizable().frame(width: 16, height: 16) }
                    else { CDSIcon(symbol: "ArrowOutSquare", size: 16) }
                    Text(opensReader ? InterfaceLanguage.text("打开预览") : "在 \(applicationName) 中打开")
                        .font(Theme.sans(14)).lineLimit(1)
                }.padding(.horizontal, 12).frame(height: 30)
            }.buttonStyle(MotionButtonStyle())
            Rectangle().fill(Theme.border).frame(width: 0.5, height: 16)
            Menu {
                Button("在 \(applicationName) 中打开") { NSWorkspace.shared.open(file.url) }
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                Divider()
                Button("下载文件…") { file.saveCopy() }
            } label: { CDSIcon(symbol: "CaretDown", size: 14).frame(width: 30, height: 30) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多打开方式")
        }.foregroundStyle(Theme.text).background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.75))
            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
    }
}

struct AttachmentTile: View {
    @EnvironmentObject var store: AppStore
    let file: LocalArtifact
    var remove: (() -> Void)?
    @ViewState private var hovered = false
    @ViewState private var lineCount: Int?
    @FocusState private var removeFocused:Bool
    private var image: Bool { file.isImage }
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Button { store.presentAttachment(file) } label: {
                ZStack {
                    Theme.surface
                    if image { AttachmentImageThumbnail(file: file).frame(width: 120, height: 120) }
                    else {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.name).font(Theme.sans(14)).lineLimit(3).multilineTextAlignment(.leading)
                            Text(lineCount.map { "\($0) 行" } ?? file.sizeLabel).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                            Spacer(minLength: 3)
                            Text(file.fileExtension.isEmpty ? "FILE" : file.fileExtension.uppercased())
                                .font(Theme.sans(11, weight: .medium)).padding(.horizontal, 6).padding(.vertical, 3)
                                .background(Theme.hover.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }
                }.frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(hovered ? Theme.quiet.opacity(0.45):Theme.border, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.045), radius: 1, y: 1)
            }.buttonStyle(.plain).help(file.name).accessibilityLabel(file.name)
            if let remove {
                Button(action: remove) { CDSIcon(symbol: "X", size: 12).frame(width: 20,height: 20).background(Theme.sidebar, in: Circle()).overlay(Circle().stroke(Theme.border, lineWidth: 0.6)) }
                    .buttonStyle(.plain).offset(x: 8, y: -8).help("Remove attachment").accessibilityLabel(InterfaceLanguage.text("Remove attachment"))
                    .focused($removeFocused).opacity(hovered || removeFocused ? 1:0).allowsHitTesting(hovered || removeFocused)
            }
        }.onHover { hovered = $0 }.task(id: file.revision) {
            lineCount = await FileTextContents.read(file)?.lineCount
        }
    }
}

struct FilePreviewPanel: View {
    @EnvironmentObject var store: AppStore
    let file: LocalArtifact
    @ViewState private var source = false
    @ViewState private var text: String?
    @ViewState private var readError: String?
    @ViewState private var copied = false
    @ViewState private var loadedRevision = ""
    // Guard rendering as well as the async callback: SwiftUI can paint the new
    // file before its task has reset the previous file's stored text.
    private var currentText: String? { loadedRevision == file.revision ? text : nil }
    private var currentReadError: String? { loadedRevision == file.revision ? readError : nil }
    private var renderable: Bool { ["md", "markdown", "html", "htm", "svg"].contains(file.fileExtension) }
    var body: some View {
        let identity = store.artifactPreviewIdentity(for: file)
        return VStack(spacing: 0) {
            if store.mode == .duet {
                duetBar(identity)
            } else {
            HStack(spacing: 6) {
                if renderable {
                    HStack(spacing: 1) {
                        modeButton("Eye", label: "预览", selected: !source) { if store.isArtifactPreviewCurrent(identity) { source = false } }
                        modeButton("Code", label: "源代码", selected: source) { if store.isArtifactPreviewCurrent(identity) { source = true } }
                    }.padding(2).background(Theme.hover.opacity(0.65), in: RoundedRectangle(cornerRadius: 8))
                }
                Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: {
                    (Text(file.presentationTitle).foregroundStyle(Theme.secondary) + Text(" · " + file.fileExtension.uppercased()).foregroundStyle(Theme.quiet))
                        .font(Theme.sans(14)).lineLimit(1).truncationMode(.tail)
                }.buttonStyle(MotionButtonStyle()).help("在访达中显示文件")
                Spacer(minLength: 8)
                if let text = currentText {
                    IconButton(icon: copied ? "Check" : "Copy", label: copied ? "已复制" : "复制文件内容") {
                        guard store.isArtifactPreviewCurrent(identity) else { return }
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
                        copied = true; DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                            if store.isArtifactPreviewCurrent(identity) { copied = false }
                        }
                    }
                }
                FileOpenActions(file: file, insidePreview: true)
                if store.mode == .code {
                    IconButton(icon: store.codeExpandedPane == "preview" ? "Collapse" : "Expand", label: "切换面板大小") {
                        if store.isArtifactPreviewCurrent(identity) { store.codeExpandedPane = store.codeExpandedPane == "preview" ? nil : "preview" }
                    }
                }
                IconButton(icon: "X", label: "关闭文件预览") { store.closeArtifactPreview(identity) }
            }.padding(.horizontal, 12).frame(height: 48)
            }
            Rectangle().fill(Theme.border).frame(height: 0.5)
            Group {
                if let readError = currentReadError { ContentUnavailableView("Unable to preview", systemImage: "doc.questionmark", description: Text(readError)) }
                else if source, let text = currentText { CodeSourceView(text: text, language: file.fileExtension) }
                else if file.isMarkdown, let text = currentText { MarkdownDocumentReader(text: text) }
                else if ["html", "htm"].contains(file.fileExtension), let text = currentText { LocalHTMLPreview(html: text, baseURL: file.url.deletingLastPathComponent()) }
                else if file.isText, let text = currentText { CodeSourceView(text: text, language: file.fileExtension) }
                else if file.isText { ProgressView().controlSize(.small) }
                else { SystemFilePreview(url: file.url) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.surface)

        }.background(Theme.canvas)
            .task(id: identity) {
                loadedRevision = file.revision
                text = nil; readError = nil; source = false; copied = false
                guard file.isText else { return }
                if file.byteCount > 2 * 1024 * 1024 { readError = "文件超过预览大小限制，请用默认应用打开。"; return }
                let contents = await FileTextContents.read(file)
                guard !Task.isCancelled, loadedRevision == file.revision,
                      store.isArtifactPreviewCurrent(identity) else { return }
                if let contents { text = contents.text } else { readError = "无法读取文件。" }
            }
    }
    private func duetBar(_ identity: ArtifactPreviewIdentity) -> some View {
        let current = { store.isArtifactPreviewCurrent(identity) }
        let ui = { (key: String) in InterfaceLanguage.text(key, locale: store.interfaceLocale) }
        return VStack(spacing: 0) {
            DuetDocumentHeader(title: file.presentationTitle, close: { store.closeArtifactPreview(identity) }) {
                Menu {
                    Button(ui("打开")) { if current() { NSWorkspace.shared.open(file.url) } }
                    Button(ui("在访达中显示")) { if current() { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } }
                    Button(ui("另存为…")) { if current() { file.saveCopy() } }
                    if let text = currentText {
                        Button(ui("复制文件内容")) {
                            guard current() else { return }
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 38, height: 38)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(ui("更多打开方式"))
            }
            HStack(spacing: 8) {
                if renderable {
                    ForEach([false, true], id: \.self) { code in
                        Button { if current() { source = code } } label: {
                            Text(ui(code ? "源代码" : "预览")).font(Theme.sans(13, weight: .medium))
                                .lineLimit(1).padding(.horizontal, 12).frame(height: 29)
                        }.buttonStyle(CallPaperButton(selected: source == code))
                            .accessibilityAddTraits(source == code ? .isSelected : [])
                            .accessibilityIdentifier(code ? "duet.document.source" : "duet.document.preview")
                    }
                }
                Spacer(minLength: 0)
                Text(file.fileExtension.uppercased()).lineLimit(1)
                Text(file.modifiedAt, style: .relative).lineLimit(1)
            }.font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                .padding(.horizontal, 16).padding(.bottom, 12)
        }.background(Theme.adaptive(0xfaf9f7, 0x262624))
    }

    private func modeButton(_ icon: String, label: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { CDSIcon(symbol: icon, size: 17).frame(width: 29, height: 27).background(selected ? Theme.surface : .clear, in: RoundedRectangle(cornerRadius: 6)) }
            .buttonStyle(MotionButtonStyle()).foregroundStyle(selected ? Theme.text : Theme.quiet).help(label).accessibilityLabel(label)
    }
}

struct SystemFilePreview: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView { QLPreviewView(frame: .zero, style: .normal)! }
    func updateNSView(_ view: QLPreviewView, context: Context) { view.previewItem = url as NSURL }
}


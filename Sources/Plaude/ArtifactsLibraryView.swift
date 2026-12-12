import SwiftUI
import AppKit
import PiKit
import OSLog

/// The signed Desktop 5 gallery owns layout, grid/list rows, header, controls
/// and menus. This adapter supplies only local files and native operations.
struct ArtifactsLibraryView: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject private var notes = LibraryItemMetadata.shared
    @ViewState private var thumbnails: [String: String] = [:]
    @ViewState private var recyclingPath: String?
    @ViewState private var error: String?
    private let promptPasteboard: NSPasteboard
    private let openPromptSource: (URL) -> Bool
    private let inspirationAvailable: Bool
    init(inspirationAvailable: Bool = !PlaudeEdition.isPublic, promptPasteboard: NSPasteboard = .general, openPromptSource: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.inspirationAvailable = inspirationAvailable
        self.promptPasteboard = promptPasteboard; self.openPromptSource = openPromptSource
    }
    private var files: [LocalArtifact] {
        store.artifactLibrary.sorted {
            let a = notes.artifact($0.id).favorite, b = notes.artifact($1.id).favorite
            return a != b ? a : $0.modifiedAt > $1.modifiedAt
        }
    }
    private var snapshot: [String: Any] {
        var result: [String: Any] = ["scene": "artifacts", "sessionID": "artifact-library:" + (store.artifactGalleryContext?.id ?? "inactive"), "locale": store.interfaceLocale,
         "busy": !store.artifactDraftAvailable || recyclingPath != nil,
         "inspirationAvailable": inspirationAvailable,
         "artifactKinds": DesktopArtifactKind.allCases.map { ["id": $0.rawValue, "title": $0.title, "icon": $0.icon] },
         "files": files.map { file -> [String: Any] in
             let kind = DesktopArtifactKind(file: file)
             return ["id": file.id, "revision": file.revision, "title": file.presentationTitle, "kind": file.typeName,
                     "size": file.sizeLabel, "updatedAt": file.modifiedAt.timeIntervalSince1970 * 1000,
                     "pinned": notes.artifact(file.id).favorite, "category": kind.rawValue,
                     "typeSlug": kind.typeSlug, "icon": kind.icon, "thumbnail": thumbnails[file.revision] ?? ""]
         }, "error": error ?? notes.readError ?? ""]
        // A public build intentionally ships neither pack. Never resolve the
        // development fallback or expose saved prompt edits in this edition.
        guard inspirationAvailable else { return result }
        let creative: [String: Any], prompts: [String: Any]
        switch CreativeLibrary.shared {
        case .success(let library): creative = library.catalog.snapshot
        case .failure: creative = ["revision": "", "entries": [], "error": InterfaceLanguage.text("效果库暂时无法加载，请重新打开产物页。", locale: store.interfaceLocale)]
        }
        switch PromptLibrary.shared {
        case .success(let library): prompts = library.snapshot
        case .failure: prompts = ["revision": "", "entries": [], "error": InterfaceLanguage.text("提示词图库暂时无法加载，请重新打开产物页。", locale: store.interfaceLocale)]
        }
        result["creativeLibrary"] = creative
        result["promptLibrary"] = prompts
        result["imagePromptEdits"] = store.imagePromptEdits
        result["creativeRequest"] = store.creativeRequest?.snapshot ?? [:]
        return result
    }
    var body: some View {
        let profile = store.profile, context = store.artifactGalleryContext
        CodePanelWebSurface(snapshot: snapshot, onAction: { action, value in
            guard let context, store.isCurrentArtifactGallery(context) else { return }
            if action == "artifactReload" { error = nil; store.reconcileArtifactLibrary(); return }
            if action == "error" {
                Logger(subsystem: "Plaude", category: "Artifacts").error("Renderer failed: \(value, privacy: .private)")
                error = InterfaceLanguage.text("产物页面加载失败，请重新打开此页面。")
                return
            }
            if !inspirationAvailable && (action == "creativeUse" || action.hasPrefix("prompt")) { return }
            if action == "creativeUse" {
                let library = try? CreativeLibrary.shared.get()
                store.useCreativeTemplate(value, profile: profile, library: library, available: recyclingPath == nil, context: context)
                return
            }
            if action == "promptEdit" {
                store.editImagePrompt(value, profile: profile, library: try? PromptLibrary.shared.get(), context: context)
                return
            }
            if action == "promptUse" || action == "promptCopy" {
                store.useImagePrompt(value, profile: profile, library: try? PromptLibrary.shared.get(), copy: action == "promptCopy", available: recyclingPath == nil, context: context, pasteboard: promptPasteboard)
                return
            }
            if action == "promptSource" {
                store.openImagePromptSource(value, profile: profile, library: try? PromptLibrary.shared.get(), context: context, open: openPromptSource)
                return
            }
            if action == "artifactPrompt" {
                if recyclingPath != nil || !store.prepareArtifactDraft(value, profile: profile, context: context) {
                    error = InterfaceLanguage.text("当前无法开始制作，请稍后重试。", locale: store.interfaceLocale)
                }
                return
            }
            if action == "artifactCreate", let kind = DesktopArtifactKind(rawValue: value) {
                if recyclingPath != nil || !store.prepareArtifactDraft(kind.prompt, profile: profile, context: context) {
                    error = InterfaceLanguage.text("当前无法开始制作，请稍后重试。", locale: store.interfaceLocale)
                }
                return
            }
            guard let request = ArtifactFileAction.decode(value),
                  let file = files.first(where: { $0.id == request.id && $0.revision == request.revision }),
                  LocalArtifact(url: file.url)?.revision == file.revision else { return }
            switch action {
            case "artifactOpen": store.previewFile = file; store.page = .conversation
            case "artifactReveal": NSWorkspace.shared.activateFileViewerSelecting([file.url])
            case "artifactPin":
                do { try notes.updateArtifact(file.id) { $0.favorite.toggle() }; error = nil }
                catch { self.error = error.localizedDescription }
            case "artifactTrash":
                guard !store.busy, recyclingPath == nil else { return }
                guard let identity = ArtifactFileIdentity(file) else { return }
                store.presentConfirmation(.init(title: "将文件移到废纸篓？", message: "仅移动这个文件，不会移动所在文件夹。您可以在访达的废纸篓中恢复。", detail: file.url.path, confirmLabel: "移到废纸篓", destructive: true) { _ in try await recycle(file, context: context, identity: identity) })
            default: break
            }
        }, desktopReference: true)
        .id(context?.id ?? "inactive-artifact-library")
        .task(id: profile) {
            // Shell tools, cleanup and Finder can remove files without sending
            // a transcript event. Poll only while this gallery is mounted.
            while !Task.isCancelled, store.profile == profile {
                await store.refreshArtifactLibrary()
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .task(id: files.map(\.revision)) {
            let current = files
            for file in current where thumbnails[file.revision] == nil {
                guard !Task.isCancelled else { return }
                let image = await ArtifactThumbnail.dataURL(for: file)
                guard !Task.isCancelled, store.profile == profile else { return }
                thumbnails[file.revision] = image ?? ""
            }
            thumbnails = thumbnails.filter { pair in current.contains { $0.revision == pair.key } }
        }
        .accessibilityIdentifier("artifacts.latest-gallery")
    }
    private func recycle(_ file: LocalArtifact, context: ArtifactGalleryContext, identity: ArtifactFileIdentity) async throws {
        guard store.isCurrentArtifactGallery(context), !store.busy, recyclingPath == nil else { throw RPCError("请等待当前任务完成后再移动文件。") }
        guard ArtifactFileIdentity(file) == identity else { throw RPCError("该路径已经改变，无法确认为单个普通文件。") }
        recyclingPath = file.id; error = nil
        defer { recyclingPath = nil }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle([file.url]) { _, problem in
                if let problem { continuation.resume(throwing: problem) } else { continuation.resume() }
            }
        }
        guard !FileManager.default.fileExists(atPath: file.url.path) else { throw RPCError("系统未确认文件已移到废纸篓，请在访达中检查。") }
        store.reconcileArtifactLibrary()
    }
}

enum DesktopArtifactKind: String, CaseIterable {
    case docs, slides, design, data, motion
    var title: String {
        let key = switch self { case .docs: "文档"; case .slides: "幻灯片"; case .design: "设计"; case .data: "数据"; case .motion: "动画" }
        return InterfaceLanguage.text(key)
    }
    var icon: String { switch self { case .docs: "File"; case .slides: "Slides"; case .design: "Palette"; case .data: "Database"; case .motion: "Animation" } }
    var typeSlug: String { self == .docs ? "pages" : rawValue }
    init(file: LocalArtifact) {
        switch file.fileExtension {
        case "pptx", "ppt", "key": self = .slides
        case "xlsx", "xls", "csv", "tsv", "json": self = .data
        case "mp4", "webm", "mov", "gif": self = .motion
        case "html", "htm", "svg", "png", "jpg", "jpeg", "webp": self = .design
        default: self = .docs
        }
    }
    var prompt: String {
        switch self {
        case .docs: "请帮我创建一份可编辑文档，生成实际 DOCX 和 PDF 文件，读取已有的相关技能并检查生成结果。内容要求："
        case .slides: "请帮我制作演示文稿，生成实际可编辑 PPTX，并提供可在本机演示的预览。读取已有的相关技能，检查每一页的内容和版式。主题与要求："
        case .design: "请帮我完成设计，使用本地 HTML/CSS/SVG 等可编辑文件，提供可运行的预览，检查桌面与窄屏效果。设计要求："
        case .data: "请帮我制作数据仪表盘，先确认真实数据来源，使用本机已配置且实际可用的连接器；保留来源与更新时间，提供本地预览和可编辑文件，不编造实时数据。数据和要求："
        case .motion: "请帮我用代码制作可编辑动画，提供本地 HTML/SVG 预览和源文件；如本机具备视频导出工具，再导出视频并核验。动画要求："
        }
    }
}

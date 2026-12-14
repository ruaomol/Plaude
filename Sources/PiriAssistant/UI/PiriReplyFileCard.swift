import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Presents a file from this turn's drop, with local actions bound to the original item provider URL.
struct PiriReplyFileCard: View {
    let file: PiriReplyFile
    var onAction: (Bool) -> Void = { _ in }
    @ViewState private var showsPreview = false
    @ViewState private var unavailable = false
    @Environment(\.colorScheme) private var colorScheme
    @CuetReducedMotion private var reduceMotion

    private var fileType: UTType { UTType(file.typeIdentifier) ?? .data }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                thumbnail
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2.5) {
                    Text(file.name)
                        .font(CuetFont.sans(14.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(detail)
                        .font(CuetFont.sans(12))
                        .foregroundStyle(palette.inkMuted)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)

                if let url = file.originalURL {
                    action("在 Finder 中显示", symbol: "folder") {
                        withOriginal(url) {
                            NSWorkspace.shared.activateFileViewerSelecting([url])
                            return true
                        }
                    }
                    .contextMenu {
                        Button("打开原文件", systemImage: "arrow.up.right") {
                            withOriginal(url) { NSWorkspace.shared.open(url) }
                        }
                    }
                } else if let preview = file.preview {
                    action("预览图片", symbol: "eye") {
                        onAction(true)
                        showsPreview = true
                    }
                    .popover(isPresented: $showsPreview) {
                        if let image = NSImage(data: preview) {
                            Image(nsImage: image)
                                .resizable()
                                .scaledToFit()
                                .frame(idealWidth: 300, maxWidth: 320, maxHeight: 270)
                                .padding(12)
                                .accessibilityLabel(file.name)
                        }
                    }
                }
            }
            if unavailable {
                Label("原文件不可用", systemImage: "exclamationmark.circle")
                    .font(CuetFont.sans(12))
                    .foregroundStyle(palette.danger)
                    .transition(.opacity.combined(with: .offset(y: -3)))
            }
        }
        .padding(13)
        .piriReplyInset()
        .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: unavailable)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var thumbnail: some View {
        if let data = file.preview {
            PiriGestureThumbnail(data: data, size: CGSize(width: 38, height: 38))
        } else {
            CuetIconTile(symbol: fileSymbol, size: 36, iconSize: 16, cornerRadius: 10)
        }
    }

    private var fileSymbol: String {
        if fileType.conforms(to: .image) { return "photo" }
        if fileType.conforms(to: .pdf) || fileType.conforms(to: .rtf) { return "doc.richtext" }
        if fileType.conforms(to: .spreadsheet) || fileType.conforms(to: .commaSeparatedText)
            || fileType.conforms(to: .tabSeparatedText) { return "tablecells" }
        if fileType.conforms(to: .sourceCode) || fileType.conforms(to: .json)
            || fileType.conforms(to: .xml) || fileType.conforms(to: .yaml) { return "curlybraces" }
        if fileType.conforms(to: .text) { return "doc.text" }
        return "doc"
    }

    private var detail: String {
        let typeName = fileType.localizedDescription ?? "文件"
        let size = file.byteCount.map { ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file) }
        return [typeName, size, file.previewsFirstPage ? "第 1 页预览" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    private func action(_ label: String, symbol: String, perform: @escaping () -> Void) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return Button(action: perform) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(palette.inkSecondary)
                .frame(width: 30, height: 30)
                .background(palette.cardWell, in: Circle())
                .overlay(Circle().strokeBorder(palette.hairline, lineWidth: 0.65))
                .contentShape(Circle())
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
        .accessibilityLabel(label)
        .help(label)
    }

    private func withOriginal(_ url: URL, action: () -> Bool) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        // Recheck the item at click time in case it moved or the supplied path now points to a link.
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular else {
            unavailable = true
            onAction(false)
            return
        }
        let ok = action()
        unavailable = !ok
        onAction(ok)
    }
}

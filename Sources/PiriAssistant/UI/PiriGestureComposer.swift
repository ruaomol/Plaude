import AppKit
import ImageIO
import SwiftUI

/// The draft sits inside the same glass surface as the input and eventual reply.
struct PiriGestureAttachmentBar: View {
    @ObservedObject var controller: PiriController
    @ObservedObject var settings: PiriSettings
    let attachment: PiriGestureAttachment

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovered = false
    @ViewState private var removeHovered = false

    private var canUseImage: Bool { settings.backend == .pi || settings.apiSupportsImages }

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        HStack(spacing: 7) {
            switch attachment {
            case .quote(let text):
                Image(systemName: "quote.opening")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.clay)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(text)
                    .lineLimit(1)
                    .truncationMode(.tail)
            case .screenRegion(let data):
                imagePreview(data, name: "圈选区域")
            case .screenShareFrame(let data, let sourceTitle):
                imagePreview(data, name: sourceTitle)
            case .droppedImage(let data, let name, _):
                imagePreview(data, name: name)
            case .document(_, let name, _):
                Image(systemName: "doc.text")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(palette.inkMuted)
                    .frame(width: 20)
                    .accessibilityHidden(true)
                Text(name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)

            Button {
                controller.removeGestureAttachment()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(removeHovered ? palette.ink : palette.inkMuted)
                    .frame(width: 20, height: 20)
                    .background(removeHovered ? palette.selected : palette.subtleFill, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.94))
            .opacity(hovered || removeHovered ? 1 : 0.65)
            .onHover { over in
                withAnimation(reduceMotion ? nil : CuetMotion.hover) { removeHovered = over }
            }
            .help("移除附件")
            .accessibilityLabel("移除附件")
        }
        .font(CuetFont.sans(11.5, weight: .medium))
        .foregroundStyle(palette.inkSecondary)
        .frame(height: 34)
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .contentShape(Rectangle())
        .onHover { over in
            withAnimation(reduceMotion ? nil : CuetMotion.hover) { hovered = over }
        }
        .contextMenu {
            Button("移除附件", systemImage: "xmark") { controller.removeGestureAttachment() }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: Text("移除附件")) { controller.removeGestureAttachment() }
    }

    @ViewBuilder
    private func imagePreview(_ data: Data, name: String) -> some View {
        PiriGestureThumbnail(data: data)
            .overlay {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .strokeBorder(.primary.opacity(0.16), lineWidth: 0.5)
            }
        Text(canUseImage ? name : "图像输入已关闭")
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

struct PiriGestureThumbnail: View {
    let data: Data
    var size = CGSize(width: 31, height: 21)
    @ViewState private var original: CGImage? = nil

    var body: some View {
        Group {
            if let original {
                Image(decorative: original, scale: 2).resizable().scaledToFill()
            } else {
                Image(systemName: "viewfinder")
                    .font(.system(size: 11, weight: .medium))
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 5))
        .accessibilityHidden(true)
        .task(id: data) {
            original = nil
            let thumbnail = await Task.detached(priority: .userInitiated) {
                guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil as CGImage? }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 160,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true
                ]
                return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
            }.value
            guard !Task.isCancelled else { return }
            original = thumbnail
        }
    }
}

import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

enum PiriRegionReferenceThumbnail {
    static func make(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 120
              ] as CFDictionary) else { return nil }
        let result = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(result as CFMutableData,
                        UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? result as Data : nil
    }
}

/// The composer retains the original image; the reply shows only this small local thumbnail.
struct PiriRegionReferenceChip: View {
    let thumbnail: Data
    let followUp: () -> Void
    let detach: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        HStack(spacing: 0) {
            Button(action: followUp) {
                HStack(spacing: 6) {
                    if let image = NSImage(data: thumbnail) {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 22, height: 17)
                            .clipShape(RoundedRectangle(cornerRadius: 3))
                    }
                    Text("圈选追问").font(CuetFont.sans(11))
                }
                .padding(.leading, 5).padding(.trailing, 6).frame(height: 25)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("继续问这张圈选")
            Button(action: detach) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .medium))
                    .frame(width: 23, height: 25)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("后续不再附带这张圈选")
            .accessibilityLabel("移除圈选引用")
        }
        .foregroundStyle(palette.inkSecondary)
        .background(palette.card, in: RoundedRectangle(cornerRadius: 6))
    }
}

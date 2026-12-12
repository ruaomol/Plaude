import AppKit
import AVFoundation
import QuickLookThumbnailing
import PiKit

/// Local content only: a real video frame, the beginning of a text document,
/// or the system thumbnail provider for images/office/PDF. No web execution.
enum ArtifactThumbnail {
    static func dataURL(for file: LocalArtifact) async -> String? {
        let image: CGImage?
        if file.isText && !["html", "htm", "svg"].contains(file.fileExtension) {
            image = await Task.detached(priority: .utility) { textPage(file) }.value
        } else if ["mp4", "mov", "m4v", "webm"].contains(file.fileExtension) {
            let asset = AVURLAsset(url: file.url)
            let duration = try? await asset.load(.duration)
            let seconds = duration.map(CMTimeGetSeconds) ?? 0
            let at = seconds.isFinite && seconds > 0 ? min(1, seconds * 0.2) : 0
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = .init(width: 960, height: 560)
            image = try? await generator.image(at: CMTime(seconds: at, preferredTimescale: 600)).image
        } else {
            let request = QLThumbnailGenerator.Request(fileAt: file.url, size: .init(width: 480, height: 280), scale: 2, representationTypes: .thumbnail)
            image = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).cgImage
        }
        guard !Task.isCancelled, LocalArtifact(url: file.url)?.revision == file.revision,
              let image, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]), data.count <= 1_400_000 else { return nil }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    private static func textPage(_ file: LocalArtifact) -> CGImage? {
        guard let handle = try? FileHandle(forReadingFrom: file.url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 24_576), !data.contains(0),
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 960, pixelsHigh: 560, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let markdown = ["md", "markdown"].contains(file.fileExtension)
        let paragraph = NSMutableParagraphStyle(); paragraph.lineSpacing = 8
        let body = NSMutableAttributedString()
        for line in text.components(separatedBy: .newlines).prefix(45) {
            let level = markdown ? line.prefix(while: { $0 == "#" }).count : 0
            let heading = (1...6).contains(level) && line.dropFirst(level).hasPrefix(" ")
            let font = heading ? NSFont.systemFont(ofSize: level == 1 ? 34 : 27, weight: .semibold) : markdown ? NSFont.systemFont(ofSize: 22) : NSFont.monospacedSystemFont(ofSize: 20, weight: .regular)
            body.append(NSAttributedString(string: (heading ? String(line.dropFirst(level + 1)) : line) + "\n", attributes: [.font: font, .foregroundColor: NSColor(calibratedWhite: 0.16, alpha: 1), .paragraphStyle: paragraph]))
        }
        NSGraphicsContext.saveGraphicsState(); defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        NSColor(calibratedWhite: 0.96, alpha: 1).setFill(); NSRect(x: 0, y: 0, width: 960, height: 560).fill()
        NSColor.white.setFill(); NSRect(x: 120, y: -120, width: 720, height: 640).fill()
        // AppKit's text drawing uses the upper edge of this unflipped rect.
        body.draw(with: NSRect(x: 160, y: 0, width: 640, height: 482), options: [.usesLineFragmentOrigin, .usesFontLeading])
        context.flushGraphics()
        return bitmap.cgImage
    }
}

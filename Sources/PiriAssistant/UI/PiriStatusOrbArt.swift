import AppKit

/// Renders the same optical fold at each menu-bar backing scale.
@MainActor
enum PiriStatusOrbArt {
    static func image(pointSize: CGFloat, active: Bool) -> NSImage? {
        let size = NSSize(width: pointSize, height: pointSize)
        let result = NSImage(size: size)
        for scale in [1, 2, 3] {
            guard let image = SiriOrb.renderMenuBarImage(pointSize: pointSize, scale: scale, active: active),
                  let raster = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { continue }
            let representation = NSBitmapImageRep(cgImage: raster)
            representation.size = size
            result.addRepresentation(representation)
        }
        return result.representations.count == 3 ? result : nil
    }
}


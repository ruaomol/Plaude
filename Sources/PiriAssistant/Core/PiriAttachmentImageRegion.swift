import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A selected region in the displayed image, measured from its upper-left corner in unit coordinates.
struct PiriAttachmentImageRegion: Equatable, Encodable, Sendable {
    let normalizedOutline: [CGPoint]
    let normalizedRect: CGRect

    private static let maximumInputBytes = 32 * 1024 * 1024
    private static let maximumSourcePixels = 120_000_000
    private static let maximumOutputSide: CGFloat = 1800
    private static let renderer = CIContext(options: [.cacheIntermediates: false])

    init?(normalizedOutline: [CGPoint]) {
        guard normalizedOutline.count >= 3,
              normalizedOutline.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        let points = normalizedOutline.map { CGPoint(x: min(1, max(0, $0.x)), y: min(1, max(0, $0.y))) }
        let bounds = Self.closedPath(through: points).normalized(using: .evenOdd).boundingBoxOfPath
        guard !bounds.isEmpty else { return nil }
        self.normalizedOutline = points
        normalizedRect = bounds
    }

    func contains(_ normalizedPoint: CGPoint) -> Bool {
        Self.closedPath(through: normalizedOutline).contains(normalizedPoint, using: .evenOdd)
    }

    private static func closedPath(through points: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        return path
    }

    private enum CodingKeys: String, CodingKey { case x, y, width, height }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(normalizedRect.minX, forKey: .x)
        try values.encode(normalizedRect.minY, forKey: .y)
        try values.encode(normalizedRect.width, forKey: .width)
        try values.encode(normalizedRect.height, forKey: .height)
    }

    func imageData(from url: URL) -> Data? {
        guard PiriReplyFile.isLocalFileURL(url),
              let file = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              file.isRegularFile == true, let byteCount = file.fileSize,
              byteCount > 0, byteCount <= Self.maximumInputBytes else { return nil }

        let decodeOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, decodeOptions),
              let identifier = CGImageSourceGetType(source),
              UTType(identifier as String)?.conforms(to: .image) == true else { return nil }
        let index = CGImageSourceGetPrimaryImageIndex(source)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
              let width = properties[kCGImagePropertyPixelWidth as String] as? Int,
              let height = properties[kCGImagePropertyPixelHeight as String] as? Int,
              width > 0, height > 0, width <= Self.maximumSourcePixels / height,
              let original = CGImageSourceCreateImageAtIndex(source, index, decodeOptions) else { return nil }

        let orientationValue = (properties[kCGImagePropertyOrientation as String] as? NSNumber)?.uint32Value ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: orientationValue) ?? .up
        let upright = CIImage(cgImage: original).oriented(forExifOrientation: Int32(orientation.rawValue))
        let bounds = upright.extent
        // Core Image uses a lower-left origin. Crop at source resolution before fitting the model image.
        let pixels = CGRect(x: bounds.minX + normalizedRect.minX * bounds.width,
                            y: bounds.maxY - normalizedRect.maxY * bounds.height,
                            width: normalizedRect.width * bounds.width,
                            height: normalizedRect.height * bounds.height).integral.intersection(bounds)
        guard !pixels.isEmpty else { return nil }

        let scale = min(1, Self.maximumOutputSide / max(pixels.width, pixels.height))
        let output = CGRect(x: 0, y: 0, width: max(1, (pixels.width * scale).rounded()),
                            height: max(1, (pixels.height * scale).rounded()))
        let scaleX = output.width / pixels.width
        let scaleY = output.height / pixels.height
        let crop = upright.cropped(to: pixels)
            .transformed(by: CGAffineTransform(translationX: -pixels.minX, y: -pixels.minY))
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
        guard let image = Self.renderer.createCGImage(crop, from: output),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }

        let outline = normalizedOutline.map { point in
            CGPoint(x: (bounds.minX + point.x * bounds.width - pixels.minX) * scaleX,
                    y: (bounds.maxY - point.y * bounds.height - pixels.minY) * scaleY)
        }
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(output)
        context.addPath(Self.closedPath(through: outline))
        context.clip(using: .evenOdd)
        context.draw(image, in: output)
        guard let maskedImage = context.makeImage() else { return nil }

        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, maskedImage, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

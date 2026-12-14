// Usage: swift Scripts/build-cuet-notification-icon.swift <source 1024px PNG> <output iconset directory>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let arguments = CommandLine.arguments
precondition(arguments.count == 3)
let input = URL(fileURLWithPath: arguments[1])
let output = URL(fileURLWithPath: arguments[2], isDirectory: true)
let source = CGImageSourceCreateWithURL(input as CFURL, nil)!
let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
let size = image.width
precondition(size == 1024 && image.height == size)
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
let rgba = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
let mark = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4, space: colorSpace, bitmapInfo: rgba)!
mark.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
mark.fill(CGRect(x: 0, y: 0, width: size, height: size))
// Only sample the original central mark. The crop stays inside the old circular plate.
let crop = image.cropping(to: CGRect(x: 190, y: 320, width: 644, height: 384))!
mark.interpolationQuality = .high
mark.draw(crop, in: CGRect(x: 150, y: 296, width: 724, height: 432))

// Remove the pale, nearly neutral plate without touching the ink or terracotta.
let pixels = mark.data!.assumingMemoryBound(to: UInt8.self)
for y in 296..<728 {
    for x in 150..<874 {
        let idx = (y * size + x) * 4
        let low = Int(min(pixels[idx], pixels[idx + 1], pixels[idx + 2]))
        let high = Int(max(pixels[idx], pixels[idx + 1], pixels[idx + 2]))
        let pale = max(0, min(1, Double(low - 218) / 24))
        let neutral = max(0, min(1, Double(24 - (high - low)) / 13))
        let mix = pale * neutral
        for channel in 0..<3 {
            let value = Double(pixels[idx + channel])
            pixels[idx + channel] = UInt8((value + (255 - value) * mix).rounded())
        }
    }
}

try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let master = mark.makeImage()!
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = points * scale
        let raster = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: px * 4, space: colorSpace, bitmapInfo: rgba)!
        raster.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        let rect = CGRect(x: 0, y: 0, width: px, height: px)
        raster.fill(rect)
        raster.interpolationQuality = .high
        raster.draw(master, in: rect)
        let png = output.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png")
        let destination = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, raster.makeImage()!, nil)
        precondition(CGImageDestinationFinalize(destination))
    }
}

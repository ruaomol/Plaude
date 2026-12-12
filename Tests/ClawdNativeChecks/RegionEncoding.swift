import AppKit
import ImageIO
@testable import Plaude

@main struct RegionEncodingChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("region-encoding-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        func image(_ width: Int, _ height: Int, noise: Bool) -> CGImage {
            var state: UInt32 = 71, bytes = [UInt8](repeating: 255, count: width * height * 4)
            for p in stride(from: 0, to: bytes.count, by: 4) {
                for channel in 0..<3 {
                    state = state &* 1664525 &+ 1013904223
                    bytes[p + channel] = noise ? UInt8(truncatingIfNeeded: state >> 24) : UInt8((p / 4 / width / 8) % 2 == 0 ? 64 : 192)
                }
            }
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: CGDataProvider(data: Data(bytes) as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
        }
        func dimensions(_ url: URL) -> [Int] {
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!, values = CGImageSourceCopyPropertiesAtIndex(source, 0, nil)! as NSDictionary
            return [values[kCGImagePropertyPixelWidth] as! Int, values[kCGImagePropertyPixelHeight] as! Int]
        }
        let small = try await ClawdRegionCapture.write(image(320, 180, noise: false), directory: folder)
        precondition(small.pathExtension == "png" && dimensions(small) == [320, 180])
        var heartbeats = 0
        let heartbeat = Task { @MainActor in while !Task.isCancelled { heartbeats += 1; try? await Task.sleep(for: .milliseconds(5)) } }
        defer { heartbeat.cancel() }
        let dense = try await ClawdRegionCapture.write(image(1600, 1400, noise: true), directory: folder)
        precondition(dense.pathExtension == "jpg" && dimensions(dense) == [1600, 1400] && heartbeats > 2)
        let encodedBytes = try Data(contentsOf: dense).count
        precondition(encodedBytes <= 5 * 1024 * 1024)
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
        do {
            _ = try await ClawdRegionCapture.write(image(4800, 3200, noise: true), directory: folder)
            preconditionFailure("An oversized capture was silently resized or accepted")
        } catch { precondition(error.localizedDescription.contains("5 MB")) }
        let after = try FileManager.default.contentsOfDirectory(atPath: folder.path).count
        precondition(after == before)
        print("PASS: lossless PNG preferred, dense JPEG fallback retains original pixels, 5 MB failure leaves no orphan, main-actor heartbeat continues during encoding; synthetic images only")
    }
}

import AppKit
import WebKit
import PiKit

@main struct ClawdNativeChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        let artwork = DesktopClawdArtwork(frame: CGRect(x: 0, y: 0, width: 216, height: 216))
        let window = NSWindow(contentRect: artwork.bounds, styleMask: [.borderless], backing: .buffered, defer: false)
        window.backgroundColor = .clear; window.isOpaque = false; window.contentView = artwork
        window.setFrameOrigin(CGPoint(x: 60, y: 60)); window.orderFrontRegardless()
        Task { @MainActor in
            do {
                var ready = ""
                artwork.onReady = { ready = $0 }
                @MainActor func waitFor(_ name: String) async throws {
                    for _ in 0..<160 {
                        if ready == name { return }
                        try await Task.sleep(nanoseconds: 50_000_000)
                    }
                    throw NSError(domain: "ClawdChecks", code: 1, userInfo: [NSLocalizedDescriptionKey: "Timed out loading \(name)"])
                }
                @MainActor func snapshot() async throws -> NSBitmapImageRep {
                    guard let web = artwork.subviews.compactMap({ $0 as? WKWebView }).last else { preconditionFailure("No native WebKit SVG surface") }
                    let image: NSImage = try await withCheckedThrowingContinuation { continuation in
                        web.takeSnapshot(with: nil) { image, error in
                            if let image { continuation.resume(returning: image) }
                            else { continuation.resume(throwing: error ?? NSError(domain: "ClawdChecks", code: 2)) }
                        }
                    }
                    return NSBitmapImageRep(data: image.tiffRepresentation!)!
                }
                var records: [[String: Any]] = []
                for name in ["clawd-static-base.svg", "clawd-idle-follow.svg", "clawd-working-thinking.svg", "clawd-react-drag.svg", "clawd-working-juggling.svg", "clawd-working-building.svg", "clawd-notification.svg", "clawd-mini-peek.svg"] {
                    let old = artwork.displayedAsset
                    ready = ""; artwork.display(name, reduced: false)
                    precondition(artwork.displayedAsset == old, "Previous pose must survive until its replacement is ready")
                    try await waitFor(name)
                    try await Task.sleep(nanoseconds: 250_000_000)
                    guard let web = artwork.subviews.compactMap({ $0 as? WKWebView }).last else { preconditionFailure("No SVG surface") }
                    let ground = try await web.evaluateJavaScript("""
                    [...document.querySelectorAll('rect')].filter(r => r.getAttribute('y')==='15' && r.getAttribute('height')==='1' && ['#000','#000000'].includes(r.getAttribute('fill')) && ((r.getAttribute('x')==='3' && r.getAttribute('width')==='9') || (r.getAttribute('x')==='-1' && r.getAttribute('width')==='17'))).length
                    """) as? Int
                    precondition(ground == 0, "Ground underline regressed in \(name)")
                    if name == "clawd-idle-follow.svg" {
                        let feet = try await web.evaluateJavaScript("document.querySelectorAll('#legs rect').length") as? Int
                        precondition(feet == 4, "Removing the ground plane removed character feet")
                        artwork.look(toward: CGPoint(x: 80, y: 30), enabled: true)
                    }
                    if name == "clawd-working-building.svg" {
                        let prop = try await web.evaluateJavaScript("document.querySelector('rect[x=\"16\"][y=\"15\"][width=\"7\"]') !== null") as? Bool
                        precondition(prop == true, "Prop shading was removed with the ground")
                    }
                    let bitmap = try await snapshot()
                    var ink = 0, transparent = 0
                    for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
                        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                        if color.alphaComponent < 0.01 { transparent += 1 }
                        if color.alphaComponent > 0.5 { ink += 1 }
                    } }
                    precondition(ink > 100, "Blank SVG: \(name)")
                    precondition(transparent > bitmap.pixelsWide * bitmap.pixelsHigh / 2, "Opaque artwork background: \(name)")
                    let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/clawd-native-" + name.replacingOccurrences(of: ".svg", with: ".png"))
                    try bitmap.representation(using: .png, properties: [:])!.write(to: output)
                    records.append(["asset": name, "inkPixels": ink, "transparentPixels": transparent])
                }
                ready = ""; artwork.display("clawd-react-drag.svg", reduced: true)
                try await waitFor("clawd-react-drag.svg")
                artwork.setPaused(true)
                let before = try await snapshot().representation(using: .png, properties: [:])!
                try await Task.sleep(nanoseconds: 350_000_000)
                let after = try await snapshot().representation(using: .png, properties: [:])!
                precondition(before == after, "Reduce Motion must freeze CSS and SMIL")
                let editor = ComposerTextView(frame: CGRect(x: 0, y: 0, width: 340, height: 64))
                editor.setMarkedText("nihao", selectedRange: NSRange(location: 5, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
                precondition(!editor.applyModelText(""), "A streaming state update erased Chinese IME composition")
                editor.insertText("你好", replacementRange: editor.markedRange()); editor.unmarkText()
                precondition(editor.string == "你好")
                let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/clawd-native-checks.json")
                try JSONSerialization.data(withJSONObject: ["assets": records, "reduceMotion": "PASS", "IME": "PASS", "retainedPreviousPose": "PASS", "noGroundUnderline": "PASS", "feetAndPropShading": "PASS"], options: [.prettyPrinted, .sortedKeys]).write(to: output)
                print("PASS: original SVG rendering and transparency, continuous pose replacement, reduced CSS/SMIL motion, Chinese IME")
                artwork.stop(); app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
}

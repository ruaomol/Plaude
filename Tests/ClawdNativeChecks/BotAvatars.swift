import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class AvatarFixture: ObservableObject {
    @Published var state = "idle"
    @Published var firstShape = "none"
    @Published var reduced = false
    @Published var pressed = false
    @Published var hovered = false
}
private struct AvatarGallery: View {
    @ObservedObject var fixture: AvatarFixture
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Bot 形象").font(Theme.sans(18, weight: .medium))
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(120), spacing: 8), count: 5), spacing: 14) {
                ForEach(Array(BotAppearance.shapes.enumerated()), id: \.offset) { index, shape in
                    VStack(spacing: 4) {
                        BotAvatarView(shape: index == 0 ? fixture.firstShape : shape.id, state: fixture.state, hovered: fixture.hovered)
                            .frame(width: 120, height: 128)
                        Text(shape.name).font(Theme.sans(12)).foregroundStyle(Theme.secondary)
                    }
                }
            }
        }.padding(28).background(Theme.canvas).environment(\.plaudeReduceMotion, fixture.reduced).environment(\.botCharacterPressed, fixture.pressed)
    }
}

@main struct BotAvatarChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-clawd-1.0.1")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let frames = folder.appendingPathComponent("avatar-frames"); try FileManager.default.createDirectory(at: frames, withIntermediateDirectories: true)
        let fixture = AvatarFixture(), host = NSHostingView(rootView: AvatarGallery(fixture: AvatarFixture()))
        host.rootView = AvatarGallery(fixture: fixture)
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 688, height: 580), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        // Behind the user's windows; no activation or keyboard focus.
        window.orderBack(nil)
        defer { window.orderOut(nil) }
        @MainActor func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        @MainActor func wait(_ check: () async throws -> Bool, line: UInt = #line) async throws {
            for _ in 0..<200 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Bot avatar did not become ready at line \(line)")
        }
        try await wait {
            let webs = all(host).compactMap { $0 as? WKWebView }
            guard webs.count == BotAppearance.shapes.count else { return false }
            for web in webs {
                if (try? await web.evaluateJavaScript("!!document.querySelector('#actor [data-part=body] use[href]')")) as? Bool != true { return false }
            }
            return true
        }
        let webs = all(host).compactMap { $0 as? WKWebView }
        let shapes = try await withThrowingTaskGroup(of: String.self) { group in
            for web in webs { group.addTask { @MainActor in try await web.evaluateJavaScript("window.plaudeBot.options.shape") as! String } }
            var found: [String] = []; for try await shape in group { found.append(shape) }; return found
        }
        precondition(Set(shapes) == Set(BotAppearance.shapes.map(\.id)))
        @MainActor func capture(_ url: URL) throws {
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(to: url)
        }
        try await Task.sleep(for: .milliseconds(600)); try capture(folder.appendingPathComponent("avatar-shapes-light.png"))
        let first = webs[0]
        // Make the owned fixture visible for compositor-backed snapshots without taking key focus.
        window.orderFront(nil)
        _ = try await first.evaluateJavaScript("window.fixtureAvatar=window.plaudeBot.svg;true")
        let resources = try await first.callAsyncJavaScript("""
        const loaded = async source => {
          const image = new Image(); image.src = source;
          try { await image.decode(); return image.naturalWidth > 0; } catch { return false; }
        };
        const texture = document.querySelector('svg[width="0"] image[href]').getAttribute('href');
        return { texture:await loaded(texture), thumbnail:await loaded('plaude-chat://reference/bot-clawd/thumbs/wizard.png'),
          unrelated:await loaded('plaude-chat://reference/clawd-mini-idle.svg') };
        """, arguments: [:], in: nil, contentWorld: .page) as! [String: Bool]
        precondition(resources == ["texture": true, "thumbnail": true, "unrelated": false], "The isolated surface did not enforce its image route")
        let snapshot = try await first.takeSnapshot(configuration: nil)
        let bitmap = NSBitmapImageRep(data: snapshot.tiffRepresentation!)!
        let paintedSamples = stride(from: 0, to: bitmap.pixelsHigh, by: 2).reduce(0) { count, y in
            count + stride(from: 0, to: bitmap.pixelsWide, by: 2).filter { x in
                guard let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
                return pixel.alphaComponent > 0.5 && pixel.redComponent > pixel.blueComponent + 0.15
            }.count
        }
        precondition(paintedSamples > 40, "WebKit decoded the Clawd texture without painting it through the SVG")
        fixture.hovered = true
        try await wait {
            (try await first.evaluateJavaScript("window.plaudeBot.options.hovered && fixtureAvatar===window.plaudeBot.svg")) as? Bool == true
        }
        try capture(folder.appendingPathComponent("avatar-hover-light.png"))
        fixture.hovered = false
        try await wait { (try await first.evaluateJavaScript("!window.plaudeBot.options.hovered")) as? Bool == true }
        fixture.pressed = true
        try await wait { (try await first.evaluateJavaScript("window.plaudeBot.options.pressed && fixtureAvatar===window.plaudeBot.svg")) as? Bool == true }
        try capture(folder.appendingPathComponent("avatar-pressed-main.png"))
        fixture.pressed = false
        fixture.state = "thinking"; fixture.firstShape = "wizard"
        try await wait {
            (try await first.evaluateJavaScript("fixtureAvatar===window.plaudeBot.svg && document.querySelector('[data-part=hat] use[href^=\"#bot-clawd-hat-wizard.\"]')!==null && window.plaudeBot.options.state==='thinking'")) as? Bool == true
        }
        for frame in 0..<66 {
            if frame == 12 { fixture.state = "sending" }
            if frame == 28 { fixture.state = "collaborating" }
            if frame == 46 { fixture.state = "receiving" }
            if frame == 56 { fixture.state = "completed" }
            try await Task.sleep(for: .milliseconds(50))
            try capture(frames.appendingPathComponent(String(format: "%03d.png", frame)))
        }
        let retention = try await first.evaluateJavaScript("fixtureAvatar===window.plaudeBot.svg && document.querySelector('[data-part=hat] use[href^=\"#bot-clawd-hat-wizard.\"]')!==null && !fixtureAvatar.outerHTML.includes('NaN')") as? Bool
        precondition(retention == true, "Activity changed the selected accessory, replaced the SVG, or produced invalid transforms")
        fixture.reduced = true; fixture.state = "working"; fixture.firstShape = "crown"
        try await Task.sleep(for: .milliseconds(160))
        for web in webs {
            let before = try await web.evaluateJavaScript("window.plaudeBot.options.reduced && window.plaudeBot.svg.outerHTML") as? String
            try await Task.sleep(for: .milliseconds(100))
            let after = try await web.evaluateJavaScript("window.plaudeBot.svg.outerHTML") as? String
            precondition(before != nil && before == after, "Reduced motion left the figure animating")
        }
        window.appearance = NSAppearance(named: .darkAqua); fixture.state = "idle"; fixture.firstShape = "none"
        try await Task.sleep(for: .milliseconds(200)); try capture(folder.appendingPathComponent("avatar-shapes-dark.png"))
        let result: [String: Any] = ["passed": true, "accessories": shapes.sorted(), "nativeResources": resources, "paintedSamples": paintedSamples, "nativeHover": true, "sameAvatarAcrossStates": true, "accessoryRetained": true, "reducedMotion": true, "frames": 66, "scope": "Native WebKit presentation fixture"]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("avatar-renderer.json"))
        print("PASS: 14 accessories, native local texture loading, retained avatar and outfit through activity changes, reduced motion")
    }
}

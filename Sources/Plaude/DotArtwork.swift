import AppKit
import SwiftUI

enum DotArtwork {
    static let root = DuetMarkArt.root
    static let catalog = Bundle(url: root.appendingPathComponent("DotArtwork.bundle"))
    static let notificationBadge = NSImage(contentsOf: root.appendingPathComponent("notification-app-icon.svg"))
    static func image(_ name: String) -> Image {
        Image(nsImage: catalog?.image(forResource: name) ?? NSImage(size: NSSize(width: 20, height: 20)))
    }

    // Project only the chosen small template. Never expose a bundle URL to WebKit.
    @MainActor static let thinkingMasks: [String: String] = {
        var result = [String: String]()
        for shape in DotState.shapes {
            guard let image = catalog?.image(forResource: "mascotShape" + shape),
                  let data = image.tiffRepresentation,
                  let png = NSBitmapImageRep(data: data)?.representation(using: .png, properties: [:]) else { continue }
            result[shape] = "data:image/png;base64," + png.base64EncodedString()
        }
        return result
    }()
}

/// The pinned demo image is an app tile, not an avatar. Inset the circular
/// mask past the baked tile stroke; preserve the original Duet art and colors.
struct DuetNotificationAvatar: View {
    let artwork: NSImage

    var body: some View {
        Image(nsImage: artwork)
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .scaleEffect(1.08)
            .clipShape(Circle())
    }
}

struct DotGlyph: View {
    let channel: DotChannel
    var size: CGFloat = 20
    @Environment(\.colorScheme) private var appearance
    var body: some View {
        ZStack {
            if channel.id != DotChannel.main.id {
                layer("Wash", Color(hex: UInt(channel.color.wash)))
            }
            layer("Line", channel.id == DotChannel.main.id ? Theme.text : Color(hex: UInt(channel.color.ink)))
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
    private func layer(_ layer: String, _ color: Color) -> some View {
        DotArtwork.image("channelGlyph" + layer + "_" + channel.glyph)
            .renderingMode(.template).resizable().foregroundStyle(color)
    }
}

// The upstream sheet contains only absolute moves, relative line pairs and closes.
// Decode the paths once per drawing, off the UI thread. Each frame keeps all layers.
actor DotDrawingLibrary {
    static let shared = DotDrawingLibrary()
    struct Sheet: Decodable {
        let side: Int, fps: Int
        let drawings: [String: Drawing]
    }
    struct Drawing: Decodable {
        let shape: String, paper: String?
        let frames: [[String: String]]
    }
    struct Frame { let ink: Path, shape: Path, paper: Path }
    struct Animation {
        let side: Int, fps: Int, shape: String, paper: String?, frames: [Frame]
    }
    private var sheet: Sheet?
    private var cache: [String: Animation] = [:]
    func animation(_ key: String) -> Animation? {
        if let cached = cache[key] { return cached }
        if sheet == nil, let data = try? Data(contentsOf: DotArtwork.root.appendingPathComponent("aibo_morning_drawings.json")) {
            sheet = try? JSONDecoder().decode(Sheet.self, from: data)
        }
        guard let sheet, let drawing = sheet.drawings[key], !drawing.frames.isEmpty else { return nil }
        let frames = drawing.frames.map { Frame(ink: Self.path($0["ink"]), shape: Self.path($0["shape"]), paper: Self.path($0["paper"])) }
        let result = Animation(side: sheet.side, fps: sheet.fps, shape: drawing.shape, paper: drawing.paper, frames: frames)
        if cache.count >= 10 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result
        return result
    }
    static func path(_ value: String?) -> Path {
        guard let value, !value.isEmpty else { return Path() }
        let bytes = Array(value.utf8)
        var i = 0, point = CGPoint.zero, path = Path(), absolute = false
        func number() -> CGFloat? {
            while i < bytes.count, bytes[i] == 32 { i += 1 }
            let negative = i < bytes.count && bytes[i] == 45
            if negative { i += 1 }
            let start = i
            var n = 0
            while i < bytes.count, (48...57).contains(bytes[i]) {
                n = n * 10 + Int(bytes[i] - 48)
                i += 1
            }
            return start == i ? nil : CGFloat(negative ? -n : n)
        }
        while i < bytes.count {
            switch bytes[i] {
            case 77: absolute = true; i += 1
            case 108: absolute = false; i += 1
            case 122: path.closeSubpath(); i += 1; continue
            case 32: i += 1; continue
            default: break
            }
            guard let x = number(), let y = number() else { return Path() }
            if absolute { point = CGPoint(x: x, y: y); path.move(to: point) }
            else { point.x += x; point.y += y; path.addLine(to: point) }
        }
        return path
    }
}

struct DotDrawing: View {
    let name: String
    var loop = false
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var scheme
    @ViewState private var clip: DotDrawingLibrary.Animation?
    @ViewState private var start = Date.now
    @ViewState private var playing = false
    var body: some View {
        Group {
            if let clip {
                TimelineView(.animation(minimumInterval: 1 / Double(clip.fps), paused: reduced || !playing)) { clock in
                    let step = max(0, Int(clock.date.timeIntervalSince(start) * Double(clip.fps)))
                    let frame = clip.frames[reduced ? 0 : loop ? step % clip.frames.count : min(step, clip.frames.count - 1)]
                    Canvas { context, size in
                        let scale = min(size.width, size.height) / CGFloat(clip.side)
                        context.scaleBy(x: scale, y: scale)
                        context.fill(frame.paper, with: .color(pigment(clip.paper)))
                        context.fill(frame.shape, with: .color(pigment(clip.shape)))
                        context.fill(frame.ink, with: .color(Theme.text), style: FillStyle(eoFill: true))
                    }
                }
            } else { Color.clear }
        }.task(id: name) {
            let next = await DotDrawingLibrary.shared.animation(name)
            guard !Task.isCancelled else { return }
            clip = next
            start = .now
        }
        .task(id: start) {
            guard let clip else { return }
            playing = true
            if !loop {
                try? await Task.sleep(for: .seconds(Double(clip.frames.count) / Double(clip.fps)))
                if !Task.isCancelled { playing = false }
            }
        }
        .onHover { if $0 && !loop && !playing && !reduced { start = .now } }
        .accessibilityHidden(true)
    }
    private func pigment(_ tone: String?) -> Color {
        switch tone {
        case "heather": Color(hex: 0xb9b5de)
        case "cactus": Color(hex: 0xa8c9ad)
        case "clay": Color(hex: 0xe99472)
        default: scheme == .dark ? Color(hex: 0x59554e) : Color(hex: 0xe9e4d9)
        }
    }
}

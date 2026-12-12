import SwiftUI
import AppKit
import CoreText

/// The desktop reference uses Phosphor/Anthropicons outlines, not SF Symbols.
/// Public Phosphor paths ship under MIT. Reference-only glyphs stay local.
struct CDSIcon: View {
    @MainActor static func templateImage(_ symbol:String,size:CGFloat)->NSImage {
        let source=OfficialGlyphs.image(symbol,size:size) ?? CDSIconCache.image(symbol)
        let image=(source?.copy() as? NSImage) ?? NSImage(size:NSSize(width:size,height:size))
        image.size=NSSize(width:size,height:size);image.isTemplate=true;return image
    }
    let symbol: String
    var size: CGFloat = 18
    var animation: CGFloat? = nil
    @Environment(\.cdsIconHovered) private var hovered
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var loopStarted = Date()
    private var loops: Bool { (OfficialGlyphs.mapping[symbol] ?? symbol) == "Code" && hovered && !reduced && animation == nil }
    private var progress: CGFloat { animation ?? (hovered && !reduced && ReferenceIconMetrics.animated.contains(OfficialGlyphs.mapping[symbol] ?? symbol) ? 100 : 0) }
    var body: some View {
        Group {
            if (OfficialGlyphs.mapping[symbol] ?? symbol) == "Code" {
                TimelineView(.animation(minimumInterval:0.1,paused:!loops)) { time in
                    let phase = max(0,time.date.timeIntervalSince(loopStarted)-0.1)
                    Glyph(symbol:symbol,size:size,progress:progress,secondary:loops && Int(phase*2)%2 == 1 ? 100 : 0)
                }
            } else { Glyph(symbol:symbol,size:size,progress:progress) }
        }
            .animation(reduced ? nil : ReferenceIconMetrics.motion(OfficialGlyphs.mapping[symbol] ?? symbol,hovered:hovered),value:progress)
            .onChange(of:loops) { _, value in if value { loopStarted = .now } }
    }
    private struct Glyph: View, Animatable {
        let symbol: String
        let size: CGFloat
        var progress: CGFloat
        var secondary: CGFloat = 0
        var animatableData: CGFloat { get { progress } set { progress = newValue } }
        var body: some View {
        Group {
            if let image = OfficialGlyphs.image(symbol, size: size, animation: progress, secondary:secondary) {
                Image(nsImage: image).resizable().scaledToFit()
            } else if let image = CDSIconCache.image(symbol) { Image(nsImage: image).resizable().scaledToFit() }
            else { Image(systemName: symbol).resizable().scaledToFit() }
        }.frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

private struct IconHoverKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var cdsIconHovered: Bool { get { self[IconHoverKey.self] } set { self[IconHoverKey.self] = newValue } }
}

/// Animate the reference font's actual ANIM outlines, using its 300 ms hover curve.
struct HoverAnimatedIcon: View {
    let symbol: String
    var size: CGFloat = 18
    var body: some View { CDSIcon(symbol:symbol,size:size) }
}


@MainActor private enum OfficialGlyphs {
    static let root = ReferenceAssets.url("native/Typography")
    static let names = (try? JSONDecoder().decode([String: UInt32].self, from: Data(contentsOf: root.appendingPathComponent("anthropicons-glyphs.json")))) ?? [:]
    static let descriptor: CTFontDescriptor? = {
        let url = root.appendingPathComponent("anthropicons-variable.woff2")
        CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()
    static let mapping = [
        "sidebar.left": "Sidebar", "sidebar.right": "SidebarRight", "square.and.pencil": "Create",
        "magnifyingglass": "Search", "text.magnifyingglass": "Search", "folder": "Folder",
        "square.stack": "Artifacts", "square.stack.3d.up": "Tool", "chevron.left.forwardslash.chevron.right": "Code",
        "ellipsis": "DotsHorizontal", "plus": "Add", "arrow.up": "ArrowUp", "arrow.down": "ArrowDown",
        "arrow.left": "ArrowLeft", "arrow.right": "ArrowRight", "arrow.down.to.line": "Download", "xmark": "X",
        "chevron.down": "CaretDown", "chevron.up.chevron.down": "CaretUpDown", "chevron.right": "CaretRight", "chevron.left": "CaretLeft",
        "doc.on.doc": "Copy", "checkmark": "Check", "arrow.clockwise": "ArrowClockwise",
        "arrow.up.left.and.arrow.down.right": "Expand", "arrow.down.right.and.arrow.up.left": "Collapse",
        "eye": "Eye", "pencil.line": "Edit", "graduationcap": "GraduationCap", "sparkles": "Star",
        "compass": "Research", "doc.text": "File", "doc": "File", "terminal": "CommandLine",
        "lightbulb": "Lightbulb", "clock.arrow.circlepath": "ExtendedThinking", "book.closed": "Scroll",
        "globe": "Globe", "checklist": "Checklist", "person.2": "Users", "shield.lefthalf.filled": "Trust",
        "exclamationmark.circle": "WarningCircle", "arrow.up.forward.square": "ArrowOutSquare",
        "arrow.triangle.branch": "GitBranch", "photo": "Image", "paperclip": "Attachment", "stop.fill": "StopFilled",
        "return": "ArrowReturn", "circle": "Circle", "checkmark.circle": "CheckCircle", "bubble.left": "Chat",
        "circle.dotted": "Circle", "circle.lefthalf.filled": "ProgressQuarter", "checkmark.circle.fill": "CheckCircleFilled",
        "thought-chain-extended-start": "ExtendedThinking", "thought-chain-direct": "Lightbulb", "thought-chain-step": "Scroll",
        "thought-chain-write-preview": "File", "thought-chain-web-search": "Globe", "thought-chain-done": "CheckCircle"
        ,"Terminal": "CommandLine", "FileDiff": "ChangesPlusMinus", "ArrowBendUpLeft": "ArrowReturn", "ListBullets": "ListBullet"
    ]
    static func glyph(_ symbol: String) -> String? {
        guard let code = names[mapping[symbol] ?? symbol], let scalar = UnicodeScalar(code) else { return nil }
        return String(scalar)
    }
    static func font(_ size: CGFloat) -> CTFont? {
        descriptor.map { descriptor in
            let variations: [NSNumber:Double] = [2003265652:ReferenceIconMetrics.weight(size),1869640570:Double(size),1095649613:0]
            return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithAttributes(descriptor,[kCTFontVariationAttribute:variations] as CFDictionary),size,nil)
        }
    }
    static var images: [String: NSImage] = [:]
    static func image(_ symbol: String, size: CGFloat, animation: CGFloat = 0, secondary: CGFloat = 0) -> NSImage? {
        let frame = Int(min(100, max(0, animation)) / 4)
        let key = symbol + ":" + String(Double(size)) + ":" + String(frame) + ":" + String(Int(secondary))
        if let cached = images[key] { return cached }
        guard let text = glyph(symbol), let base = font(size) else { return nil }
        let variations: [NSNumber:Double] = [1095649613:Double(frame*4),1095650610:Double(secondary),2003265652:ReferenceIconMetrics.weight(size),1869640570:Double(size)]
        let animatedDescriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontVariationAttribute:variations] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(animatedDescriptor, size, nil)
        var character = Array(text.utf16)[0], glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1),
              let path = CTFontCreatePathForGlyph(font, glyph, nil) else { return nil }
        // Keep the camera fixed while the outline morphs; per-frame centering jitters.
        let bounds = CTFontCreatePathForGlyph(base, glyph, nil)?.boundingBoxOfPath ?? path.boundingBoxOfPath
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(NSColor.black.cgColor)
            context.translateBy(x: (size - bounds.width) / 2 - bounds.minX, y: (size - bounds.height) / 2 - bounds.minY)
            context.addPath(path); context.fillPath(); return true
        }
        image.isTemplate = true; images[key] = image; return image
    }
}

struct CDSLabel: View {
    let title: String
    let symbol: String
    var size: CGFloat = 18
    @Environment(\.locale) private var locale
    var body: some View { HStack(spacing:8) { CDSIcon(symbol:symbol,size:size);Text(InterfaceLanguage.text(title,locale:locale.identifier)) } }
}

@MainActor private enum CDSIconCache {
    static var cache: [String: NSImage] = [:]
    static let names: [String: String] = [
        "sidebar.left": "sidebar-simple", "sidebar.right": "sidebar", "square.and.pencil": "note-pencil",
        "magnifyingglass": "magnifying-glass", "text.magnifyingglass": "magnifying-glass", "folder": "folder-simple",
        "square.stack": "stack", "square.stack.3d.up": "stack", "chevron.left.forwardslash.chevron.right": "code",
        "ellipsis": "dots-three", "plus": "plus", "arrow.up": "arrow-up", "arrow.down": "arrow-down",
        "arrow.down.to.line": "arrow-line-down", "xmark": "x", "chevron.down": "caret-down",
        "chevron.up.chevron.down": "caret-up-down", "chevron.right": "caret-right", "chevron.left": "caret-left",
        "doc.on.doc": "copy", "checkmark": "check", "arrow.clockwise": "arrow-clockwise",
        "arrow.up.left.and.arrow.down.right": "arrows-out-simple", "arrow.down.right.and.arrow.up.left": "arrows-in-simple",
        "eye": "eye", "pencil.line": "pencil-simple", "graduationcap": "graduation-cap", "sparkles": "sparkle",
        "compass": "compass", "doc.text": "file-text", "doc": "file", "terminal": "terminal-window",
        "lightbulb": "lightbulb", "clock.arrow.circlepath": "clock-counter-clockwise", "book.closed": "scroll",
        "globe": "globe", "checklist": "list-checks", "person.2": "users", "shield.lefthalf.filled": "shield-half",
        "exclamationmark.circle": "warning-circle", "arrow.up.forward.square": "arrow-square-up-right",
        "arrow.triangle.branch": "git-branch", "photo": "image", "paperclip": "paperclip", "stop.fill": "stop",
        "return": "arrow-bend-down-left", "circle": "circle", "checkmark.circle": "check-circle", "bubble.left": "note-pencil",
        "circle.dotted": "clock-counter-clockwise", "circle.lefthalf.filled": "circle", "checkmark.circle.fill": "check-circle",
        "Headphones":"headphones"
    ]
    static func image(_ symbol: String) -> NSImage? {
        if let image = cache[symbol] { return image }
        let url: URL
        if symbol.hasPrefix("thought-chain-") {
            url = ReferenceAssets.url("native/Activity/Icons/\(symbol).svg")
        } else {
            let name = names[symbol] ?? symbol
            let directory = Bundle.main.resourceURL?.appendingPathComponent("Icons")
            let bundled = directory?.appendingPathComponent(name + ".svg")
            url = bundled.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
                ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Resources/Icons/\(name).svg")
        }
        guard let svg = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let normalized = svg.replacingOccurrences(of: "currentColor", with: "#000000")
            .replacingOccurrences(of: #"var\(--fill-\d+,\s*[^)]+\)"#, with: "#000000", options: .regularExpression)
        guard let data = normalized.data(using: .utf8), let image = NSImage(data: data) else { return nil }
        image.isTemplate = true; cache[symbol] = image
        return image
    }
}

import PiKit
import SwiftUI
import CoreText
import struct PiriAssistant.PlaudeSelectableText

extension View {
    func plaudeSelectableText() -> some View { modifier(PlaudeSelectableText()) }
}

/// NSTextView also serves as the shared field editor for search and settings.
/// Only change the selection paint. Marked text, ranges and syntax colors
/// remain under the editor's control.
@MainActor final class TextSelectionAppearance: NSObject {
    override init() {
        super.init()
        for name in [NSTextView.didChangeSelectionNotification, NSText.didBeginEditingNotification,
                     NSControl.textDidBeginEditingNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(update(_:)), name: name, object: nil)
        }
    }

    @objc private func update(_ notification: Notification) {
        guard let view = notification.object as? NSTextView ??
                (notification.object as? NSControl)?.currentEditor() as? NSTextView else { return }
        var attributes = view.selectedTextAttributes
        if attributes[.backgroundColor] as? NSColor == Theme.selectionBackground { return }
        attributes[.backgroundColor] = Theme.selectionBackground
        if attributes[.foregroundColor] as? NSColor == .selectedTextColor {
            attributes.removeValue(forKey: .foregroundColor)
        }
        view.selectedTextAttributes = attributes
    }
}

// Use the stable property wrapper on CLT SDKs that omit the new SwiftUI State macro plugin.
typealias ViewState<Value> = SwiftUI.State<Value>

/// All reference UI resources ship with this app. Source-tree fallback is for
/// local Swift builds and never reads the original app or a user cache.
enum ReferenceAssets {
    static let root: URL = {
        if let url = Bundle.main.resourceURL?.appendingPathComponent("ChatReference"), FileManager.default.fileExists(atPath:url.path) { return url }
        return PlaudeEdition.resourceRoot.appendingPathComponent("Resources/Reference/ClaudeUI/runtime")
    }()
    static func url(_ path: String) -> URL { root.appendingPathComponent(path) }
}

private struct PlaudeReduceMotionKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var plaudeReduceMotion: Bool {
        get { self[PlaudeReduceMotionKey.self] }
        set { self[PlaudeReduceMotionKey.self] = newValue }
    }
}

enum Theme {
    // CDS semantic tokens. Native controls share the source CSS's ink/alpha
    // roles; the sidebar material is sampled from the supplied original UI.
    static let canvas = adaptive(0xfcfcfb, 0x151515)
    static let sidebar = adaptive(0xfbfaf9, 0x111111)
    static let surface = adaptive(0xffffff, 0x20201f)
    static let text = adaptive(0x0b0b0b, 0xf0efec)
    static let hover = ink(lightAlpha:0.05,darkAlpha:0.075)
    static let selected = ink(lightAlpha:0.10,darkAlpha:0.15)
    static let secondary = adaptive(0x52514e, 0xc3c2b7)
    static let border = ink(lightAlpha:0.10,darkAlpha:0.10)
    static let primaryFill = adaptive(0x0b0b0b,0xffffff)
    static let primaryHover = adaptive(0x2c2c2a,0xe1e0d9)
    static let secondaryFill = Color.white.opacity(0.10)
    static let secondaryHover = ink(lightAlpha:0.05,darkAlpha:0.14)
    static let clay = Color(hex: 0xc6613f)
    static let activity = Color(hex: 0xd97757)
    static let positive = Color(hex:0x527850)
    static let positiveHover = Color(hex:0x60885e)
    static let quiet = adaptive(0x898781, 0x898781)
    static let rail = adaptive(0xdeddda, 0x41413f)
    static let selectionBackground = NSColor(name: nil) { appearance in
        if appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua {
            return NSColor(srgbRed: 217/255, green: 119/255, blue: 87/255, alpha: 0.34)
        }
        return NSColor(srgbRed: 198/255, green: 97/255, blue: 63/255, alpha: 0.24)
    }
    static let softClay = adaptive(0xf1dfd5, 0x49382f)
    static let success = adaptive(0x5b7457, 0x9bae8c)
    private static func ink(lightAlpha:Double,darkAlpha:Double) -> Color {
        Color(nsColor:NSColor(name:nil) { appearance in
            let dark = appearance.bestMatch(from:[.darkAqua,.aqua]) == .darkAqua
            return NSColor(srgbRed:dark ? 1 : 11/255,green:dark ? 1 : 11/255,blue:dark ? 1 : 11/255,alpha:dark ? darkAlpha : lightAlpha)
        })
    }
    static func adaptive(_ light: UInt, _ dark: UInt) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255, alpha: 1)
        })
    }
    private static let fontsReady: Bool = {
        let root = ReferenceAssets.url("native/Typography")
        for file in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where ["woff2", "ttf"].contains(file.pathExtension) {
            CTFontManagerRegisterFontsForURL(file as CFURL, .process, nil)
        }
        return NSFont(name: "AnthropicSansVariable-TextRegular", size: 14) != nil
    }()
    static func sans(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        if design == .monospaced { return .system(size: size, weight: weight, design: design) }
        return font(size, family: "Sans", weight: weight).map { Font($0) } ?? .system(size: size, weight: weight)
    }
    static func nsSans(_ size: CGFloat) -> NSFont {
        font(size, family: "Sans", weight: .regular).map { $0 as NSFont } ?? .systemFont(ofSize: size)
    }
    static func serif(_ size: CGFloat) -> Font {
        font(size, family: "Serif", weight: .regular).map { Font($0) } ?? .custom("Georgia", fixedSize: size)
    }
    static func nsSerif(_ size:CGFloat)->NSFont {
        font(size,family:"Serif",weight:.regular).map { $0 as NSFont } ?? NSFont(name:"Georgia",size:size) ?? .systemFont(ofSize:size)
    }
    static func conversation(_ size: CGFloat, family: String, weight: Font.Weight = .regular) -> Font {
        switch family {
        case "sans": return sans(size, weight: weight)
        case "system": return .system(size: size, weight: weight)
        case "mono": return .system(size: size, weight: weight, design: .monospaced)
        default:
            // Original --font-cjk-serif-sc deliberately uses PingFang SC.
            // Serif changes Latin glyphs; Chinese keeps the source's sans face.
            return font(size, family: "Serif", weight: weight).map { Font($0) } ?? .custom("Georgia", fixedSize: size)
        }
    }
    private static let fontCache = NSCache<NSString, NSFont>()
    private static func font(_ size: CGFloat, family: String, weight: Font.Weight) -> CTFont? {
        _ = fontsReady
        let value: Double = weight == .bold ? 700 : weight == .semibold ? 600 : weight == .medium ? 500 : 400
        let key = "\(family)-\(size)-\(value)" as NSString
        if let cached = fontCache.object(forKey: key) { return cached as CTFont }
        guard let base = NSFont(name: "Anthropic\(family)Variable-TextRegular", size: size) else { return nil }
        let variations: [NSNumber: Double] = [NSNumber(value: 2003265652): value, NSNumber(value: 1869640570): Double(size)]
        let cjkWeight = weight == .bold || weight == .semibold ? "Semibold" : weight == .medium ? "Medium" : "Regular"
        let fallback = CTFontDescriptorCreateWithNameAndSize("PingFangSC-\(cjkWeight)" as CFString, size)
        let descriptor = CTFontDescriptorCreateCopyWithAttributes(CTFontCopyFontDescriptor(base), [kCTFontVariationAttribute: variations, kCTFontCascadeListAttribute: [fallback]] as CFDictionary)
        let result = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        fontCache.setObject(result as NSFont, forKey: key)
        return result
    }
}


extension Color {
    init(hex: UInt) { self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255) }
}

struct QuietButton: ButtonStyle {
    var selected = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(Theme.text)
            .background(configuration.isPressed ? Theme.hover : selected ? Theme.hover.opacity(0.75) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(RoundedRectangle(cornerRadius: 7))
            .modifier(MotionFeedback(pressed: configuration.isPressed, hovered: false))
    }
}

struct IconButton: View {
    let icon: String
    let label: String
    var action: () -> Void
    @ViewState private var hovered = false
    @Environment(\.locale) private var locale
    var body: some View {
        Button(action: action) {
            CDSIcon(symbol: icon, size: 20).frame(width: 32, height: 32)
        }.buttonStyle(ReferenceButtonStyle()).foregroundStyle(Theme.secondary)
            .help(InterfaceLanguage.text(label,locale:locale.identifier)).accessibilityLabel(InterfaceLanguage.text(label,locale:locale.identifier))
    }
}

/// One hit area and glyph size across the pinned, collapsed and preview headers.
struct SidebarToggleButton: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @ViewState private var hovered = false
    private var label: String { store.sidebarVisible ? "隐藏侧边栏（⌘B）" : "显示侧边栏（⌘B）" }
    var body: some View {
        if store.mode != .bot {
        Button { store.toggleSidebar() } label: {
            CDSIcon(symbol: "Sidebar", size: 16)
                .offset(x: hovered && enabled && !reduced ? -0.75 : 0)
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: hovered && enabled)
                .frame(width: 24, height: 28)
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(ReferenceButtonStyle()).foregroundStyle(Theme.text).help(InterfaceLanguage.text(label,locale:store.interfaceLocale)).accessibilityLabel(InterfaceLanguage.text(label,locale:store.interfaceLocale))
            .accessibilityIdentifier("workspace-sidebar-toggle")
            .onHover { hovered = $0; store.sidebarHover($0) }
        }
    }
}

/// The in-product identity shares the installed app icon's crab/sunburst mark.
struct PlaudeMark: View {
    var size: CGFloat = 42
    var body: some View {
        OfficialSpark(size: size)
    }
}

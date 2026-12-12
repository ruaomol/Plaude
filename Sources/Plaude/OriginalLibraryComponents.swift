import SwiftUI
import AppKit

/// The shipped Claude pictograms, extracted from literal SVG declarations.
/// Geometry and the separate light/dark artwork are retained in Resources/Illustrations.
struct OriginalIllustration: View {
    @Environment(\.colorScheme) private var colorScheme
    let name: String
    var size: CGFloat = 80
    var body: some View {
        Group {
            if let image = OriginalIllustrationImages.image(name: name, dark: colorScheme == .dark) {
                Image(nsImage: image).resizable().scaledToFit()
            } else { Color.clear }
        }.frame(width: size, height: size).accessibilityHidden(true)
    }
}

@MainActor private enum OriginalIllustrationImages {
    static var cache: [String: NSImage] = [:]
    static func image(name: String, dark: Bool) -> NSImage? {
        guard ["projects", "artifacts", "connectors", "plugins", "skills"].contains(name) else { return nil }
        let key = name + (dark ? "-dark" : "")
        if let image = cache[key] { return image }
        let bundled = Bundle.main.resourceURL?.appendingPathComponent("Illustrations/\(key).svg")
        let source = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Illustrations/\(key).svg")
        guard let url = [bundled, source].compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}

/// Native counterpart of the original tabbed-list-first-run banner.
struct FirstRunBanner: View {
    @Environment(\.plaudeContentWidth) private var contentWidth
    @Environment(\.locale) private var locale
    let title: String
    let detail: String
    let illustration: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(InterfaceLanguage.text(title,locale:locale.identifier)).font(Theme.sans(16, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(InterfaceLanguage.text(detail,locale:locale.identifier)).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let actionTitle, let action {
                    Button(InterfaceLanguage.text(actionTitle,locale:locale.identifier),action:action).buttonStyle(OriginalLibraryButtonStyle(primary:true))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if contentWidth >= 500 {
                OriginalIllustration(name: illustration, size: 64).padding(.trailing, 20)
            }
        }.padding(20).frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .background(Theme.adaptive(0xf1f0ee, 0x262624), in: RoundedRectangle(cornerRadius: 12))
    }
}

struct OriginalLibraryButtonStyle: ButtonStyle {
    var primary = false
    var compact = false
    func makeBody(configuration: Configuration) -> some View {
        OriginalLibraryButton(label: configuration.label, primary: primary, compact: compact, pressed: configuration.isPressed)
    }
    private struct OriginalLibraryButton<Label: View>: View {
        let label: Label
        let primary: Bool
        let compact: Bool
        let pressed: Bool
        @Environment(\.isEnabled) private var enabled
        @ViewState private var hovered = false
        var body: some View {
            label.font(Theme.sans(compact ? 13 : 14, weight: .medium))
                .foregroundStyle(primary ? Theme.canvas : Theme.text)
                .padding(.horizontal, 12).frame(minWidth: compact ? 58 : nil, minHeight: compact ? 30 : 32)
                .modifier(ReferenceControlFeedback(pressed:pressed,kind:primary ? .primary : .secondary,radius:8))
        }
    }
}

struct OriginalLibrarySearchField: View {
    let placeholder: String
    @Binding var text: String
    var hideCloseWhenEmpty = false
    var close: () -> Void
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 8) {
            CDSIcon(symbol: "Search", size: 17).foregroundStyle(Theme.secondary)
            TextField(placeholder, text: $text).textFieldStyle(.plain).font(Theme.sans(14))
                .focused($focused).onExitCommand(perform: close)
            if !hideCloseWhenEmpty || !text.isEmpty {
                IconButton(icon: "X", label: "关闭搜索", action: close)
            }
        }.padding(.leading, 12).padding(.trailing, 4).frame(height: 40)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.border, lineWidth: 0.7))
            .onAppear { focused = true }
    }
}

struct OriginalLibraryNoMatches: View {
    let message: String
    var reset: () -> Void
    var body: some View {
        VStack(spacing: 16) {
            Text(message).font(Theme.sans(14)).foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button("清除搜索", action: reset).buttonStyle(OriginalLibraryButtonStyle())
        }.frame(maxWidth: .infinity).padding(.vertical, 64)
    }
}

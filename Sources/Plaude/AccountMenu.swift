import SwiftUI

// Account menus and help dialogs use the original CDS renderer in SidebarWebSurface.
/// macOS menu shortcut: separate system glyphs. Anthropic Sans has no ⌘, so a concatenated "⌘," renders a broken comma.
struct MenuShortcut: View {
    let chord: String
    var body: some View {
        Text(chord).font(.system(size: 12)).foregroundStyle(Theme.quiet).accessibilityHidden(true)
    }
    static func glyphs(_ chord: String) -> [String] {
        let modifiers = ["⌘", "⇧", "⌥", "⌃"]
        var rest = chord
        var result: [String] = []
        while let prefix = modifiers.first(where: { rest.hasPrefix($0) }) {
            result.append(prefix)
            rest.removeFirst(prefix.count)
        }
        if !rest.isEmpty { result.append(rest) }
        return result.isEmpty ? [chord] : result
    }
}


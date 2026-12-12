import SwiftUI

private struct BotCharacterPressedKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var botCharacterPressed: Bool {
        get { self[BotCharacterPressedKey.self] }
        set { self[BotCharacterPressedKey.self] = newValue }
    }
}

/// Bot surfaces share one interruptible layout spring. Controls retain CDS
/// paint/press behavior; only the character itself can lift or compress.
enum BotMotion {
    static let layout = AppMotion.layout
    static let state = AppMotion.state
    static func step(reduced: Bool, forward: Bool = true) -> AnyTransition {
        AppMotion.detail(reduced: reduced, forward: forward)
    }
}

private struct BotCharacterButtonStyle: ButtonStyle {
    @Environment(\.plaudeReduceMotion) private var reduced
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.botCharacterPressed, !reduced && configuration.isPressed)
    }
}

struct BotContactButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        ReferenceButtonStyle(kind: .contact, radius: 12).makeBody(configuration: configuration)
            .environment(\.botCharacterPressed, configuration.isPressed)
    }
}

extension View {
    func botCharacterButton() -> some View { buttonStyle(BotCharacterButtonStyle()) }
}

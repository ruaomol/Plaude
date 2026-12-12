import AppKit
import SwiftUI
import PiKit

/// The companion's floating UI shares the main window's CDS paint and ink.
/// Its original pixel character remains the visual signature.
enum ClawdChrome {
    static let face = Theme.canvas
    static let faceShade = Theme.hover
    static let ink = Theme.text
    static let secondary = Theme.secondary
    static let line = Theme.border
    static let hover = Theme.hover
    static let accent = Theme.activity
    static let accentInk = Color.white
    static let selection = Theme.selected.opacity(0.65)
}

extension ClawdProviderSkin {
    static func active(mode: WorkspaceMode, provider: CodeProvider) -> ClawdProviderSkin {
        guard mode == .code else { return .plaude }
        switch provider {
        case .codex: return .codexDragon
        case .antigravity: return .antigravityCat
        case .pi: return .plaude
        }
    }

    var accentHexLight: String {
        switch self {
        case .codexDragon: return "#465af4"
        case .antigravityCat: return "#7c3aed"
        case .plaude: return "#d97757"
        }
    }

    var accentHexDark: String {
        switch self {
        case .codexDragon: return "#9ca6fc"
        case .antigravityCat: return "#c4b5fd"
        case .plaude: return "#d97757"
        }
    }

    var inkCGColor: CGColor {
        switch self {
        case .codexDragon: return CGColor(srgbRed: 70/255, green: 90/255, blue: 244/255, alpha: 1)
        case .antigravityCat: return CGColor(srgbRed: 124/255, green: 58/255, blue: 237/255, alpha: 1)
        case .plaude: return CGColor(srgbRed: 217/255, green: 119/255, blue: 87/255, alpha: 1)
        }
    }

    var providerMarkKind: CodeProviderMark.Kind {
        switch self {
        case .codexDragon: return .codex
        case .antigravityCat: return .antigravity
        case .plaude: return .pi
        }
    }

    var bubbleAccent: Color {
        switch self {
        case .codexDragon: return Theme.adaptive(0x465AF4, 0x9CA6FC)
        case .antigravityCat: return Theme.adaptive(0x7C3AED, 0xC4B5FD)
        case .plaude: return ClawdChrome.accent
        }
    }

    var softAccent: Color {
        switch self {
        case .codexDragon: return Theme.adaptive(0xE8EBFF, 0x262B54)
        case .antigravityCat: return Theme.adaptive(0xF0E9FE, 0x2F2250)
        case .plaude: return Theme.softClay
        }
    }

    var mascotName: String {
        switch self {
        case .codexDragon: return "Codex"
        case .antigravityCat: return "Antigravity"
        case .plaude: return InterfaceLanguage.text("小 C")
        }
    }

    var bubbleFace: Color {
        switch self {
        case .codexDragon: return Theme.adaptive(0xFCFCFF, 0x22242C)
        case .antigravityCat: return Theme.adaptive(0xFFFFFF, 0x22212B)
        case .plaude: return ClawdChrome.face
        }
    }

    func bubbleBorder(dark: Bool) -> Color {
        switch self {
        case .codexDragon:
            return Theme.adaptive(0x5B6BF5, 0x9CA6FC).opacity(dark ? 0.36 : 0.28)
        case .antigravityCat:
            return Theme.adaptive(0x7C3AED, 0xC4B5FD).opacity(dark ? 0.36 : 0.26)
        case .plaude:
            return ClawdChrome.line.opacity(dark ? 0.95 : 0.85)
        }
    }

    var burstColors: [Color] {
        switch self {
        case .codexDragon:
            return [Color(hex: 0x9CA6FC), Color(hex: 0x465AF4), Color(hex: 0xCFD5FF), Color(hex: 0x7C8CFA)]
        case .antigravityCat:
            return [Color(hex: 0x7C3AED), Color(hex: 0x60A5FA), Color(hex: 0xE879F9), Color(hex: 0xA78BFA)]
        case .plaude:
            return [ClawdChrome.secondary.opacity(0.7)]
        }
    }
}

/// Live broadcast of the active Code provider mascot skin so Call, Screen Share,
/// Floating Island, Side Ball, and Music surfaces stay 100% synchronized with mode switches.
@MainActor final class ClawdProviderSkinState: ObservableObject {
    static let shared = ClawdProviderSkinState()
    @Published var active: ClawdProviderSkin = .plaude

    func sync(mode: WorkspaceMode, provider: CodeProvider) {
        let next = ClawdProviderSkin.active(mode: mode, provider: provider)
        if active != next { active = next }
    }
}

struct ClawdSurface:View {
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.colorScheme) private var colorScheme
    var tailX:CGFloat=0
    var tailOnTop=false
    var inset=false
    var showsTail=true
    var selected=false
    var thought=false
    var skin: ClawdProviderSkin = .plaude
    private var outline:ClawdBubbleShape { .init(tailX:tailX,tailOnTop:tailOnTop,showsTail:showsTail,corner:showsTail ? 16:10,thought:thought) }
    var body:some View {
        let dark = colorScheme == .dark
        let base = selected ? ClawdChrome.selection : inset ? ClawdChrome.hover : skin.bubbleFace
        outline.fill(base.opacity(thought ? (dark ? 0.94 : 0.95) : (dark ? 0.96 : 0.98)))
            .overlay(outline.stroke(skin.bubbleBorder(dark: dark), lineWidth: skin == .plaude ? 0.65 : 0.8))
            .shadow(color: skin == .plaude ? .clear : skin.bubbleAccent.opacity(dark ? 0.16 : 0.08), radius: thought ? 6 : 4, y: 2)
            .animation(reduced ? nil : .easeInOut(duration: 0.18), value: thought)
    }
}

/// Same paint compression, hover timing and glyph animation as other CDS buttons.
struct ClawdButtonStyle:ButtonStyle {
    enum Emphasis { case quiet,secondary,accent }
    var selected=false
    var emphasis=Emphasis.quiet
    var radius:CGFloat=8
    var skin: ClawdProviderSkin = .plaude
    func makeBody(configuration:Configuration)->some View {
        let customAccent = emphasis == .accent && skin != .plaude
        configuration.label
            .foregroundStyle(emphasis == .accent ? Color.white : Theme.text)
            .background {
                if customAccent {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(skin.bubbleAccent.opacity(configuration.isPressed ? 0.82 : 1))
                }
            }
            .modifier(ReferenceControlFeedback(pressed:configuration.isPressed,kind:customAccent ? .ghost : emphasis == .accent ? .brand : emphasis == .secondary ? .secondary : .ghost,expanded:selected,radius:radius))
            .modifier(ClawdHoverFeedback())
    }
}

private struct ClawdControlSoundKey:EnvironmentKey {
    static let defaultValue:((ClawdSoundCue)->Void)? = nil
}
extension EnvironmentValues {
    var clawdControlSound:((ClawdSoundCue)->Void)? {
        get { self[ClawdControlSoundKey.self] }
        set { self[ClawdControlSoundKey.self]=newValue }
    }
}

/// Retain the system button's keyboard, accessibility and cancellation rules.
/// Activation sounds belong to its action, never to a mouse-down gesture.
struct ClawdButton<Label:View>:View {
    @Environment(\.clawdControlSound) private var sound
    let cue:ClawdSoundCue?
    let action:()->Void
    let label:Label
    init(sound:ClawdSoundCue? = .select,action:@escaping ()->Void,@ViewBuilder label:()->Label) {
        cue=sound;self.action=action;self.label=label()
    }
    var body:some View {
        Button { if let cue { sound?(cue) };action() } label: { label }
    }
}
extension ClawdButton where Label == Text {
    init(_ title:LocalizedStringKey,sound:ClawdSoundCue? = .select,action:@escaping ()->Void) {
        self.init(sound:sound,action:action,label:{ Text(title) })
    }
}

/// One quiet tick on entry; leaving, disabling and redisplaying stay silent.
struct ClawdHoverFeedback:ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.clawdControlSound) private var sound
    @ViewState private var inside=false
    func body(content:Content)->some View {
        content.onHover { value in
            if value && !inside && enabled { sound?(.tick) }
            inside=value
        }
    }
}

/// Local floating controls use a small lift; their hit targets and labels stay put.
/// The original CDS outline animation still runs for glyphs that provide one.
struct ClawdIconFeedback:ViewModifier {
    var rotation:Double=0
    @Environment(\.cdsIconHovered) private var hovered
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content:Content)->some View {
        content.scaleEffect(hovered && !reduced ? 1.06:1)
            .rotationEffect(.degrees(hovered && !reduced ? rotation:0))
            .offset(y:hovered && !reduced ? -0.5:0)
            .animation(reduced ? nil:.easeOut(duration:0.16),value:hovered)
    }
}

struct ClawdSymbol:View {
    enum Kind { case send,open,chevron,close,microphone,stop,reply,read,back,phone,hangUp,speaker,voice }
    let kind:Kind
    static func symbol(_ kind:Kind)->String {
        switch kind {
        case .send: return "ArrowUp"
        case .open: return "ArrowOutSquare"
        case .chevron: return "CaretDown"
        case .close: return "X"
        case .microphone: return "Microphone"
        case .stop: return "StopFilled"
        case .reply: return "CaretRight"
        case .back: return "CaretLeft"
        case .read: return "Book"
        case .phone,.hangUp: return "Phone"
        case .voice: return "Voice"
        case .speaker: return "Speaker"
        }
    }
    @MainActor static func image(_ kind:Kind,size:CGFloat)->NSImage {
        CDSIcon.templateImage(symbol(kind),size:size)
    }
    var body:some View {
        GeometryReader { geometry in
            CDSIcon(symbol:Self.symbol(kind),size:min(geometry.size.width,geometry.size.height))
                .rotationEffect(.degrees(kind == .hangUp ? 135:0))
                .modifier(ClawdIconFeedback())
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityHidden(true)
    }
}

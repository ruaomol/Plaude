import AppKit
import SwiftUI

// Duet's phone, ph-box, ph-tabs and message surfaces. Colors follow the
// public deck in light mode. Dark mode keeps the two speakers distinct.
enum CallPaper {
    static let page = Theme.adaptive(0xf9f9f7, 0x1b1b19)
    static let panel = Theme.adaptive(0xf7f6f2, 0x1e1e1c)
    static let raised = Theme.adaptive(0xfbfbf9, 0x282826)
    static let card = Theme.adaptive(0xffffff, 0x2c2c29)
    static let selected = Theme.adaptive(0xededeb, 0x42423e)
    static let reply = Theme.adaptive(0xeceae4, 0x33322e)
    static let input = Theme.adaptive(0xf6c7b2, 0x633f32)
    static let inputInk = Theme.adaptive(0x524640, 0xe5d4ca)
    static let quiet = Theme.adaptive(0x73726b, 0xadaaa0)
    static let outline = Theme.adaptive(0x141413, 0xf2f0eb).opacity(0.14)
    static let out = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.45)
}

extension View {
    func callPaper(radius: CGFloat, fill: Color = CallPaper.raised, lifted: Bool = true) -> some View {
        let shell = RoundedRectangle(cornerRadius: radius, style: .circular)
        return background {
            shell.fill(fill)
                .overlay(shell.stroke(CallPaper.outline.opacity(lifted ? 1 : 0.58), lineWidth: 0.8))
                .shadow(color: .black.opacity(lifted ? 0.045 : 0), radius: 5, y: 3)
                .allowsHitTesting(false)
        }
    }
}

struct CallPaperButton: ButtonStyle {
    var selected = false
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(Feedback(pressed: configuration.isPressed, selected: selected, primary: primary))
    }
    private struct Feedback: ViewModifier {
        let pressed: Bool, selected: Bool, primary: Bool
        @Environment(\.isEnabled) var enabled
        @Environment(\.plaudeReduceMotion) var reduced
        @ViewState var hovering = false
        func body(content: Content) -> some View {
            content
                .foregroundStyle(primary ? CallPaper.page : selected ? Theme.text : Theme.secondary)
                .background {
                    Capsule(style: .circular).fill(primary ? (hovering ? Theme.primaryHover : Theme.primaryFill)
                                   : selected ? CallPaper.selected : hovering ? Theme.hover : .clear)
                }
                .contentShape(Capsule())
                .environment(\.cdsIconHovered, hovering && enabled)
                .opacity(enabled ? (pressed ? 0.78 : 1) : 0.4)
                .scaleEffect(reduced || !pressed ? 1 : 0.96)
                .onHover { hovering = $0 }
                .animation(reduced ? nil : .easeOut(duration: 0.14), value: pressed)
                .animation(reduced ? nil : AppMotion.hover, value: hovering)
        }
    }
}

@MainActor struct CallPhoneIcon: View {
    enum Glyph: String {
        case plus = "Add", mic = "Microphone", talk = "Voice", chat = "Chat", tasks = "Tasks"
        case menu = "Menu", chatOn = "ChatFilled", tasksOn = "TasksFilled", make = "Create", desk = "Laptop"
        case bulb = "Lightbulb", search = "Search", document = "Document", pin = "PinFilled", ticket = "Ticket"
        case channels, channel, mark, apps
    }
    let glyph: Glyph
    let size: CGFloat
    init(_ glyph: Glyph, _ size: CGFloat) { self.glyph = glyph; self.size = size }
    static let images: [String: NSImage] = {
        guard let data = try? Data(contentsOf: DotArtwork.root.appendingPathComponent("phone-icons.json")),
              let svg = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return svg.compactMapValues {
            let source = $0.replacingOccurrences(of: "<svg ", with: "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"64\" height=\"64\" ")
            return NSImage(data: Data(source.utf8))
        }
    }()
    var body: some View {
        if let image = Self.images[glyph.rawValue] {
            Image(nsImage: image).renderingMode([Glyph.mark, .channels, .channel].contains(glyph) ? .original : .template)
                .resizable().frame(width: size, height: glyph == .mark ? size * 0.8 : size)
                .accessibilityHidden(true)
        }
    }
}

// The original Duet mark runs on its own 83 ms clock. Audio events only select clips.
struct CallDuetInk: View {
    let activity: ClawdCallActivityState
    let reduced: Bool
    @ViewState private var art: DuetMarkArt?
    @ViewState private var start = Date.now
    private var clip: DuetMarkArt.Clip {
        switch activity {
        case .working, .thinking, .dialing: .work
        case .speaking, .typing, .transcribing: .write
        case .taskCompleted: .done
        default: .idle
        }
    }
    var body: some View {
        ZStack {
            if let art {
                let still = reduced || activity == .muted || activity == .ended || activity == .awaitingInput
                TimelineView(.animation(minimumInterval: DuetMarkArt.interval, paused: still)) { tick in
                    let step = still ? 0 : max(0, Int(tick.date.timeIntervalSince(start) / DuetMarkArt.interval))
                    let frame = art.frame(clip, step: step)
                    Canvas { context, size in
                        context.translateBy(x: size.width / 2, y: size.height / 2)
                        let scale = size.width / 76
                        context.scaleBy(x: scale, y: scale)
                        context.fill(frame.shape, with: .color(Theme.activity))
                        context.fill(frame.ink, with: .color(Theme.text))
                    }
                }
            }
        }
        .task { art = try? await DuetMarkArt.shared.value }
        .onChange(of: clip) { _, _ in start = .now }
        .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct CallTaskCount: View {
    let count: Int
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : String(count))
                .font(Theme.sans(10, weight: .semibold)).monospacedDigit()
                .foregroundStyle(.white).padding(.horizontal, 4).frame(minWidth: 16, minHeight: 16)
                .background(Theme.activity, in: Capsule())
                .overlay(Capsule(style: .circular).stroke(CallPaper.raised, lineWidth: 1))
                .contentTransition(.numericText())
                .animation(reduced ? nil : AppMotion.state, value: count)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

/// One revision-aware three-line viewport. A passive side flyout uses its
/// own shell as the bubble, so opening a tray never mounts a second caption.
struct CallIslandSpeech: View {
    let caption: ClawdCallIslandPresentation.Caption
    let side: Bool
    let reduced: Bool

    var body: some View {
        let size: CGFloat = side ? 14 : 12
        let identity = "\(caption.messageID):\(caption.input)"
        ClawdIslandRollingCaption(
            text: side ? caption.text : caption.text.replacingOccurrences(of: "\n", with: " "),
            font: Theme.sans(size), nsFont: Theme.nsSans(size),
            color: caption.input ? Theme.secondary : Theme.text, lineSpacing: side ? 3 : 2,
            maxLines: 3, alignment: .leading, reduced: reduced
        )
        .modifier(ClawdCallMessageArrival(identity: identity, reduced: reduced))
        .id(identity).transition(.identity)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: caption.text))
        .accessibilityIdentifier(side ? "clawd.island.side.caption" : "clawd.island.caption")
        .allowsHitTesting(false)
    }
}

struct CallIslandControl: View {
    let symbol: String
    let title: String
    let selected: Bool
    let id: String
    let side: Bool
    let action: () -> Void
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        Button(action: action) {
            Group {
                if symbol == "Microphone" { CallPhoneIcon(.mic, side ? 20 : 18) }
                else { CDSIcon(symbol: symbol, size: side ? 17 : 15) }
            }
            .foregroundStyle(selected ? Theme.text : Theme.secondary)
            .frame(width: side ? 36 : 28, height: side ? 32 : 30)
        }.buttonStyle(CallPaperButton(selected: selected))
            .animation(reduced ? nil : .easeOut(duration: 0.15), value: selected)
            .help(InterfaceLanguage.text(title)).accessibilityLabel(InterfaceLanguage.text(title))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("clawd.island." + id)
    }
}

import SwiftUI

// Native port of the product page's L6 canvas. Its centered shape and ink
// paths have independent contours (especially the rays around the check).
struct DuetMarkArt {
    enum Clip: String, CaseIterable { case idle, work, write, done }
    struct Frame { let shape: Path, ink: Path }
    static let interval = 0.083
    static let shared = Task.detached(priority: .userInitiated) { try DuetMarkArt(root: DotArtwork.root) }
    let frames: [Clip: [Frame]]
    let captions: [String: [String: String]]

    init(root: URL) throws {
        let decoder = JSONDecoder()
        let data = try Data(contentsOf: root.appendingPathComponent("duet-mark.json"))
        let raw = try decoder.decode([String: [[String]]].self, from: data)
        frames = try Dictionary(uniqueKeysWithValues: Clip.allCases.map { clip in
            guard let pairs = raw[clip.rawValue], !pairs.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
            return (clip, try pairs.map { pair -> Frame in
                guard pair.count == 2 else { throw CocoaError(.fileReadCorruptFile) }
                return try Frame(shape: Self.path(pair[0]), ink: Self.path(pair[1]))
            })
        })
        captions = try decoder.decode([String: [String: String]].self,
            from: Data(contentsOf: root.appendingPathComponent("login-captions.json")))
    }

    private static func path(_ value: String) throws -> Path {
        var result = Path()
        for contour in value.split(separator: "Z") {
            guard contour.first == "M" else { throw CocoaError(.fileReadCorruptFile) }
            for (index, pair) in contour.dropFirst().split(separator: "L").enumerated() {
                let fields = pair.split(separator: " ")
                guard fields.count == 2, let x = Double(fields[0]), let y = Double(fields[1]) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let p = CGPoint(x: x, y: y)
                if index == 0 { result.move(to: p) } else { result.addLine(to: p) }
            }
            result.closeSubpath()
        }
        return result
    }

    func frame(_ clip: Clip, step: Int) -> Frame {
        let sequence = frames[clip]!
        return sequence[step % sequence.count]
    }
}

struct DuetMarkTargets: PreferenceKey {
    var header: Anchor<CGRect>?
    var welcome: Anchor<CGRect>?
    static let defaultValue = Self()
    static func reduce(value: inout Self, nextValue: () -> Self) {
        let next = nextValue()
        value.header = next.header ?? value.header
        value.welcome = next.welcome ?? value.welcome
    }
}

// Keep one drawing mounted. The two slots only report layout, so the header
// can catch it mid-flight without rebuilding the transcript or the editor.
struct DuetMark: View {
    enum Activity: Equatable {
        case welcome, idle, work, write, waiting

        @MainActor static func current(_ store: AppStore, welcome: Bool) -> Self {
            if welcome { return .welcome }
            if store.isCancelling || !store.questions.isEmpty || !store.permissions.isEmpty { return .waiting }
            guard store.isSubmitting || store.isRunning else { return .idle }
            return store.transcript.items.last?.kind == .assistant ? .write : .work
        }
    }

    struct Playback: Equatable {
        let session: String?
        let activity: Activity
        let completion: Date?

        // An old successful transcript can be restored while switching channels.
        // Celebrate only a completion observed during this very turn.
        func justFinished(after previous: Self) -> Bool {
            session == previous.session && completion != nil && completion != previous.completion &&
                activity == .idle && (previous.activity == .work || previous.activity == .write)
        }
    }

    let target: CGRect
    let activity: Activity
    let locale: String
    let session: String?
    let completion: Date?
    let paused: Bool
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var artwork: DuetMarkArt?
    @ViewState private var started = Date.now
    @ViewState private var finished: Date?
    @ViewState private var held: Date?
    private var playback: Playback { Playback(session: session, activity: activity, completion: completion) }
    private var large: Bool { activity == .welcome }
    private var stopped: Bool { reduced || paused || activity == .waiting }
    private var statusText: String? {
        guard !paused, activity == .work else { return nil }
        return if locale == "en-US" { "Thinking it through" }
          else { InterfaceLanguage.text("正在思考", locale: locale) }
    }

    var body: some View {
        ZStack {
            Circle().fill(Theme.canvas)
                .overlay(Circle().strokeBorder(Theme.border, lineWidth: 0.55))
                .shadow(color: .black.opacity(0.045), radius: 3, y: 2)
                .frame(width: 44, height: 44).opacity(large ? 0 : 1)
            if let artwork {
                TimelineView(.animation(minimumInterval: DuetMarkArt.interval, paused: stopped)) { tick in
                    let now = held ?? tick.date
                    let step = reduced ? 0 : max(0, Int(now.timeIntervalSince(started) / DuetMarkArt.interval))
                    let done = finished.map { max(0, Int(now.timeIntervalSince($0) / DuetMarkArt.interval)) }
                    let pose = Pose(activity: activity, step: step, done: done, reduced: reduced, art: artwork)
                    Canvas { context, size in
                        context.translateBy(x: size.width / 2, y: size.height / 2)
                        context.scaleBy(x: 2.25, y: 2.25)
                        pose.draw(in: &context)
                    }
                    .frame(width: 180, height: 120)
                    .scaleEffect(min(target.width, 180) / 180)
                    .overlay {
                        if large {
                            caption(artwork, pose: pose)
                                .frame(width: target.width, height: 40)
                                .offset(y: target.height / 2 + 20)
                                .transition(.opacity)
                        }
                    }
                }
            }
        }
        .frame(width: 180, height: 120)
        .overlay {
            if let status = statusText {
                Text(status).font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.text)
                    .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(Theme.border, lineWidth: 0.45) }
                    .shadow(color: .black.opacity(0.07), radius: 3, y: 2)
                    .offset(y: target.height / 2 + 1)
                    .transition(reduced ? .identity : .opacity.combined(with: .offset(y: -3)))
                    .accessibilityIdentifier("duet.mark.working")
            }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.20), value: statusText)
        .position(x: target.midX, y: target.midY)
        .animation(reduced ? nil : AppMotion.layout, value: large)
        .allowsHitTesting(false)
        .accessibilityHidden(!large && statusText == nil)
        .task {
            guard let value = try? await DuetMarkArt.shared.value, !Task.isCancelled else { return }
            artwork = value
            started = .now
        }
        .onChange(of: playback) { before, after in
            if before.activity != after.activity || before.session != after.session {
                started = .now
                finished = !stopped && after.justFinished(after: before) ? .now : nil
            }
        }
        .onChange(of: paused, initial: true) { _, pause in
            if pause {
                // Park at a complete line, even if typing began halfway through a word.
                let elapsed = max(0, Date.now.timeIntervalSince(started))
                let step = Int(elapsed / DuetMarkArt.interval)
                held = large ? started.addingTimeInterval(Double(step / Pose.length * Pose.length + 19) * DuetMarkArt.interval) : .now
            } else if let held {
                started.addTimeInterval(Date.now.timeIntervalSince(max(held, started)))
                self.held = nil
            }
        }
    }

    private func caption(_ art: DuetMarkArt, pose: Pose) -> some View {
        let sentence = art.captions[locale]?[pose.line] ?? art.captions["en-US"]?[pose.line] ?? ""
        let count = Int(ceil(pose.reveal * Double(sentence.count)))
        return HStack(spacing: 3) {
            Text(verbatim: String(sentence.prefix(count)))
                .font(Theme.sans(23, weight: .semibold)).foregroundStyle(Theme.text)
                .lineLimit(1).minimumScaleFactor(0.65)
            RoundedRectangle(cornerRadius: 1).fill(Theme.secondary)
                .frame(width: 6, height: 23).opacity(!stopped && pose.cursor ? 0.82 : 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: sentence))
    }

    // The channel header and the welcome scene use the same choreography. One clock samples both ink and caption.
    // The actual Pi stream, draft and accessibility label never type in.
    struct Pose {
        static let length = 43
        let frame: DuetMarkArt.Frame
        let scene: Int
        let beat: Int
        let still: Bool
        var line: String { "aibo_login_can_" + ["plan_week", "make_things", "take_actions"][scene] }
        var reveal: Double { still ? 1 : min(1, max(0, min(Double(beat - 1) / 12, Double(41 - beat) / 5))) }
        var cursor: Bool { beat < 14 || beat > 35 || (beat - 14) % 12 < 6 }

        init(activity: Activity, step: Int, done: Int?, reduced: Bool, art: DuetMarkArt) {
            still = reduced
            let celebrating = activity == .idle && (done ?? Int.max) < art.frames[.done]!.count && !reduced
            let cycle = reduced ? 0 : max(0, step - (done == nil ? 0 : art.frames[.done]!.count))
            scene = (cycle / Self.length) % 3
            beat = cycle % Self.length
            if reduced || activity == .waiting {
                frame = art.frame(.idle, step: 0)
            } else if celebrating, let done {
                frame = art.frame(.done, step: done)
            } else {
                let clip: DuetMarkArt.Clip = activity == .write ? .write : activity == .work ? .work : .idle
                frame = art.frame(clip, step: cycle)
            }
        }

        func draw(in context: inout GraphicsContext) {
            // Both contours belong to the same product-page frame. Captions
            // never replace, trim, or clip the original ink.
            context.fill(frame.shape, with: .color(Theme.activity))
            context.fill(frame.ink, with: .color(Theme.adaptive(0x141413, 0xf2f0eb)))
        }
    }
}

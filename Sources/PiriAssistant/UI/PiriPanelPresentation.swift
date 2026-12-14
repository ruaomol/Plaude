import AppKit
import Combine

/// The presentation clock is independent of the conversation state and the window's order state.
struct PiriPanelMotion {
    enum Profile {
        case window, workspace, workspaceDismiss, reply, disclosure, cardWidth, cardHeight, composer, composerDismiss
    }

    struct Sample: Equatable {
        let position: Double
        let velocity: Double
    }

    private struct Flight {
        let start: TimeInterval
        let duration: TimeInterval
        let frequency: Double
        let initial: Sample
    }

    let target: Double
    private var flight: Flight?

    init(visible: Bool = false) {
        self.init(value: visible ? 1 : 0)
    }

    init(value: Double) { target = value }

    var end: TimeInterval? { flight.map { $0.start + $0.duration } }

    func sample(at time: TimeInterval) -> Sample {
        guard let flight, time < flight.start + flight.duration else {
            return Sample(position: target, velocity: 0)
        }
        let elapsed = max(0, time - flight.start)
        // The exact critically damped spring uses both parts of the last presentation frame.
        let displacement = flight.initial.position - target
        let tangent = flight.initial.velocity + flight.frequency * displacement
        let decay = exp(-flight.frequency * elapsed)
        let offset = (displacement + tangent * elapsed) * decay
        let velocity = (flight.initial.velocity - tangent * flight.frequency * elapsed) * decay
        let tailStart = flight.duration * 0.65
        guard elapsed > tailStart else {
            return Sample(position: target + offset, velocity: velocity)
        }
        // Bring the analytical spring to its exact endpoint without snapping its asymptotic tail.
        let tailDuration = flight.duration - tailStart
        let t = (elapsed - tailStart) / tailDuration
        let cover = t * t * t * (10 + t * (-15 + 6 * t))
        let derivative = 30 * t * t * (1 - t) * (1 - t) / tailDuration
        return Sample(position: target + offset * (1 - cover), velocity: velocity * (1 - cover) - offset * derivative)
    }

    func retarget(visible: Bool, at time: TimeInterval, reduceMotion: Bool, firstFrameDelay: TimeInterval = 0,
                  profile: Profile = .window) -> Self {
        retarget(to: visible ? 1 : 0, growing: visible, at: time, reduceMotion: reduceMotion,
                 firstFrameDelay: firstFrameDelay, profile: profile)
    }

    func resize(to value: Double, at time: TimeInterval, reduceMotion: Bool, delay: TimeInterval = 0,
                profile: Profile = .cardHeight) -> Self {
        if reduceMotion { return Self(value: value) }
        return retarget(to: value, growing: value > target, at: time, reduceMotion: false,
                        firstFrameDelay: delay, profile: profile)
    }

    private func retarget(to value: Double, growing: Bool, at time: TimeInterval, reduceMotion: Bool,
                          firstFrameDelay: TimeInterval = 0, profile: Profile) -> Self {
        let duration: TimeInterval
        let frequency: Double
        switch profile {
        case .window:
            duration = reduceMotion ? 0.10 : (growing ? 0.40 : 0.22)
            frequency = reduceMotion ? 70 : (growing ? 17 : 30)
        case .workspace:
            duration = reduceMotion ? 0.16 : (growing ? 0.38 : 0.30)
            frequency = growing ? 14.5 : 17.5
        case .workspaceDismiss:
            duration = reduceMotion ? 0.14 : 0.28
            frequency = reduceMotion ? 28 : 19.5
        case .reply:
            duration = reduceMotion ? 0.18 : (growing ? 0.38 : 0.42)
            frequency = reduceMotion ? 24 : (growing ? 14.5 : 13)
        case .disclosure:
            duration = reduceMotion ? 0.14 : PiriWorkspaceMotion.disclosureDuration
            frequency = reduceMotion ? 28 : 14.2
        case .cardWidth:
            duration = growing ? 0.25 : 0.30
            frequency = growing ? 23 : 21
        case .cardHeight:
            duration = growing ? 0.42 : 0.34
            frequency = growing ? 13.5 : 16.0
        case .composer:
            duration = growing ? 0.48 : 0.52
            frequency = growing ? 12.4 : 11.6
        case .composerDismiss:
            duration = reduceMotion ? 0.14 : 0.28
            frequency = reduceMotion ? 28 : 18.5
        }
        var motion = Self(value: value)
        motion.flight = Flight(start: time + firstFrameDelay, duration: duration, frequency: frequency,
                               initial: sample(at: time))
        return motion
    }
}

/// Morphs the workspace glass rectangle directly between its full resting frame and the orb's circular
/// silhouette so WindowServer's native CABackdropLayer physically rolls up 100% behind the Metal orb
/// instead of stalling at half-height on tall component cards.
struct PiriWorkspaceTransform {
    let paintedRect: CGRect
    let cornerRadius: CGFloat
    let contentLift: CGFloat

    init(rect: CGRect, orb: CGPoint, progress: CGFloat, identity: PiriWorkspacePayload.Identity?,
         orbDiameter: CGFloat = PiriOrbPlacement.orbRadius * 2) {
        let p = min(1, max(0, progress))
        guard p < 0.9999 else {
            paintedRect = rect
            cornerRadius = PiriWorkspaceMotion.cornerRadius
            contentLift = 0
            return
        }
        let orbGlass = orbDiameter * 0.80
        let composer = identity == .composer
        let heightReveal = Self.smooth(p, from: 0.02, to: 0.96)
        // Hold full width during the initial roll-up so component cards never squish horizontally,
        // then gather width cleanly into the orb circle in the final collapse phase.
        let widthReveal = Self.smooth(p, from: 0.02, to: composer ? 0.86 : 0.66)
        let dockIntoOrb = Self.smooth(p, from: 0.0, to: composer ? 0.72 : 0.42)

        let width = orbGlass + (rect.width - orbGlass) * widthReveal
        let height = orbGlass + (rect.height - orbGlass) * heightReveal
        let centerX = orb.x + (rect.midX - orb.x) * widthReveal

        let opensBelow = rect.midY >= orb.y
        let minY: CGFloat
        if opensBelow {
            let anchoredTop = rect.minY - 6 * (1 - heightReveal)
            let orbTop = orb.y - height / 2
            minY = orbTop + (anchoredTop - orbTop) * dockIntoOrb
            contentLift = -10 * (1 - heightReveal)
        } else {
            let anchoredBottom = rect.maxY + 6 * (1 - heightReveal)
            let orbBottom = orb.y + height / 2
            let maxY = orbBottom + (anchoredBottom - orbBottom) * dockIntoOrb
            minY = maxY - height
            contentLift = 10 * (1 - heightReveal)
        }

        paintedRect = CGRect(x: centerX - width / 2, y: minY, width: width, height: height)
        let morphedRadius = (orbGlass / 2) + (PiriWorkspaceMotion.cornerRadius - orbGlass / 2) * heightReveal
        cornerRadius = min(min(width, height) / 2, morphedRadius)
    }

    func contains(_ point: CGPoint, cornerRadius: CGFloat) -> Bool {
        guard paintedRect.contains(point) else { return false }
        let r = max(0.001, min(cornerRadius, paintedRect.width / 2, paintedRect.height / 2))
        let inset = paintedRect.insetBy(dx: r, dy: r)
        let dx = max(0, inset.minX - point.x, point.x - inset.maxX) / r
        let dy = max(0, inset.minY - point.y, point.y - inset.maxY) / r
        return dx * dx + dy * dy <= 1
    }

    private static func smooth(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (value - start) / max(0.0001, end - start)))
        return t * t * (3 - 2 * t)
    }
}

enum PiriWorkspaceContent: Equatable {
    case hidden, composer, transcript, reply, failure

    static func resolve(phase: PiriPhase, transcript: String, response: String) -> Self {
        let hasQuestion = transcript.contains { !$0.isWhitespace }
        return switch phase {
        case .dormant: .hidden
        case .thinking: .reply
        case .listening: hasQuestion ? .transcript : .hidden
        case .typing: .composer
        case .responding, .idle: response.contains { !$0.isWhitespace } ? .reply : (hasQuestion ? .transcript : .hidden)
        case .error: .failure
        }
    }
}

enum PiriWorkspacePayload: Equatable {
    enum Identity: Hashable {
        case composer, transcript, reply(Int), failure(Int)
    }

    struct Draft: Equatable {
        let text: String
        let attachment: PiriGestureAttachment?
        let notice: String?
        let canSubmit: Bool
        let isListening: Bool
        let isVoiceReady: Bool
    }

    struct Reply: Equatable {
        let turn: Int
        var question: String
        let answer: String
        let activity: PiriActivity?
        let activities: [PiriActivity]
        let showsMusicControls: Bool
        let cards: [PiriReplyCard]
        let file: PiriReplyFile?
        let links: PiriReplyLinks
        var isUpdatingFollowUp: Bool
        var isFollowUpLiveSpeech: Bool
        var isFollowUpListening: Bool

        init(turn: Int, question: String, answer: String, activity: PiriActivity?, activities: [PiriActivity] = [],
             showsMusicControls: Bool, cards: [PiriReplyCard] = [], file: PiriReplyFile? = nil,
             usesMusicReceipt: Bool = false, isUpdatingFollowUp: Bool = false,
             isFollowUpLiveSpeech: Bool = false, isFollowUpListening: Bool = false) {
            self.turn = turn
            self.question = question
            self.answer = answer
            self.activity = activity
            self.activities = activities
            self.showsMusicControls = showsMusicControls
            self.file = file
            self.isUpdatingFollowUp = isUpdatingFollowUp
            self.isFollowUpLiveSpeech = isFollowUpLiveSpeech
            self.isFollowUpListening = isFollowUpListening
            var confirmed: [(url: URL, title: String?)] = []
            self.cards = cards.coalescingReplyCards().filter { card in
                guard case .link(let url) = card else { return true }
                confirmed.append((url, nil))
                return false
            }
            self.links = PiriReplyLinks(text: usesMusicReceipt ? "" : answer, confirmed: confirmed)
        }

        func updatingFollowUp(question: String, isLiveSpeech: Bool) -> Self {
            var copy = self
            copy.question = question
            copy.isUpdatingFollowUp = true
            copy.isFollowUpLiveSpeech = isLiveSpeech
            copy.isFollowUpListening = isLiveSpeech
            return copy
        }

        func withFollowUpListening(_ listening: Bool) -> Self {
            var copy = self
            copy.isFollowUpListening = listening
            return copy
        }
    }

    case composer(Draft), transcript(String), reply(Reply), failure(turn: Int, question: String, message: String)

    var identity: Identity {
        switch self {
        case .composer: .composer
        case .transcript: .transcript
        case .reply(let reply): .reply(reply.turn)
        case .failure(let turn, _, _): .failure(turn)
        }
    }
}

/// Content changes inside the mounted glass. Opacity retargets when the surface enters or leaves.
struct PiriWorkspaceMotion {
    struct Frame: Equatable {
        let sample: PiriPanelMotion.Sample
        let payload: PiriWorkspacePayload?
        let isCurrent: Bool
        let height: CGFloat
        var width: CGFloat = PiriOrbPlacement.standardWorkspaceWidth
        var targetWidth: CGFloat = PiriOrbPlacement.standardWorkspaceWidth

        var progress: CGFloat { CGFloat(min(1, max(0, sample.position))) }
        var acceptsInput: Bool { isCurrent && progress >= 0.56 }
        static let hidden = Self(sample: .init(position: 0, velocity: 0), payload: nil, isCurrent: false,
                                 height: PiriWorkspaceMotion.compactHeight)

        func presentedHeight(in layout: PiriOrbPlacement.Layout) -> CGFloat {
            min(height, layout.workspaceHeightLimit)
        }

        func presentedRect(in layout: PiriOrbPlacement.Layout) -> CGRect {
            layout.workspaceRect(height: presentedHeight(in: layout), width: width)
        }

        func contentWidth(in layout: PiriOrbPlacement.Layout) -> CGFloat {
            min(targetWidth, layout.workspaceWidth)
        }
    }

    static let compactHeight: CGFloat = 46
    static let maximumHeight: CGFloat = 408
    static let cornerRadius: CGFloat = 23
    static let disclosureDuration: TimeInterval = 0.38
    static let transcriptFontSize: CGFloat = 14.5
    static let conversationHorizontalPadding: CGFloat = 18
    static let conversationVerticalPadding: CGFloat = 15

    private static func transcriptWidth(_ text: String) -> CGFloat {
        let minimum: CGFloat = 92
        let font = NSFont.systemFont(ofSize: transcriptFontSize, weight: .regular)
        let textWidth = (text as NSString).size(withAttributes: [.font: font]).width
        return min(PiriOrbPlacement.standardWorkspaceWidth,
                   max(minimum, ceil((textWidth + 28) / 0.93 + 24)))
    }

    private let replyWidth: CGFloat
    init(replyWidth: CGFloat = PiriOrbPlacement.standardWorkspaceWidth) {
        self.replyWidth = replyWidth
        widthMotion = PiriPanelMotion(value: Double(replyWidth))
    }

    private var desired: PiriWorkspacePayload?
    private var mounted: PiriWorkspacePayload?
    private var spring = PiriPanelMotion()
    private var heightMotion = PiriPanelMotion(value: Double(PiriWorkspaceMotion.compactHeight))
    private var widthMotion: PiriPanelMotion
    private var disclosureStartedAt: TimeInterval?
    private var disclosureDeadline: TimeInterval?
    private var disclosureHeightCorrection = PiriPanelMotion(value: 0)
    private var pendingFastDismiss = false
    private var reduceMotion = false

    var needsFrames: Bool {
        spring.end != nil || heightMotion.end != nil || widthMotion.end != nil
            || disclosureDeadline != nil
    }

    mutating func measure(_ height: CGFloat, for identity: PiriWorkspacePayload.Identity, at now: TimeInterval) -> Frame {
        let current = frame(at: now)
        guard current.isCurrent, current.payload?.identity == identity, height.isFinite, height > 0 else { return current }
        if disclosureDeadline != nil, case .reply = identity {
            let target = Double(min(Self.maximumHeight, max(Self.compactHeight, height)))
            let justStarted = disclosureStartedAt.map { now - $0 < 0.035 } ?? false
            if justStarted && abs(target - Double(current.height)) > 42 {
                // Safety net: if SwiftUI reports the target height in one jump instead of incremental frames,
                // glide the outer glass smoothly on the matching disclosure curve instead of snapping.
                disclosureStartedAt = nil
                disclosureDeadline = nil
                heightMotion = heightMotion.resize(to: target, at: now, reduceMotion: reduceMotion, profile: .disclosure)
            } else {
                // The Animatable disclosure region presents an eased height each frame. Track it 1:1.
                heightMotion = PiriPanelMotion(value: target)
            }
            return frame(at: now)
        }
        let target = Double(min(Self.maximumHeight, max(Self.compactHeight, ceil(height))))
        if abs(heightMotion.target - target) > 0.5 {
            // Before the first visible frame we can use the actual resting size immediately.
            // Give the width a short lead without keeping the new line hidden through its reveal.
            let delay = identity == .transcript && target > current.height ? transcriptWrapDelay(at: now) : 0
            heightMotion = current.progress < 0.03 ? PiriPanelMotion(value: target)
                : heightMotion.resize(to: target, at: now, reduceMotion: reduceMotion, delay: delay)
        }
        return frame(at: now)
    }

    mutating func beginDisclosure(at now: TimeInterval) {
        guard !reduceMotion, spring.target == 1, case .reply? = mounted?.identity else { return }
        if disclosureDeadline == nil, heightMotion.end != nil {
            // Preserve the painted edge if a disclosure begins while the initial reply is still growing.
            let remaining = heightMotion.sample(at: now).position - heightMotion.target
            disclosureHeightCorrection = PiriPanelMotion(value: remaining).resize(to: 0, at: now, reduceMotion: false)
            heightMotion = PiriPanelMotion(value: heightMotion.target)
        }
        disclosureStartedAt = now
        disclosureDeadline = now + Self.disclosureDuration + 0.12
    }

    func tracksDisclosure(for identity: PiriWorkspacePayload.Identity, at now: TimeInterval) -> Bool {
        guard let deadline = disclosureDeadline, now < deadline, spring.target == 1,
              case .reply = identity else { return false }
        return mounted?.identity == identity
    }

    private func transcriptWrapDelay(at now: TimeInterval) -> TimeInterval {
        guard let end = widthMotion.end else { return 0 }
        let remaining = max(0, widthMotion.target - widthMotion.sample(at: now).position - 3)
        // Small width changes occur during a word's own arrival. Reserve the
        // full lead only for a genuine expansion from a narrow capsule.
        let lead = 0.075 * min(1, remaining / 26)
        return min(lead, max(0, end - now))
    }

    /// Holds the orb at 100% until the visible content card or composer pill has completely rolled up
    /// into the orb's circular silhouette and unmounted, guaranteeing strict two-stage separation.
    static func orbDismissDelay(for frame: Frame, composerRetracting: Bool, reduceMotion: Bool) -> TimeInterval {
        if composerRetracting {
            return reduceMotion ? 0.14 : 0.28
        }
        guard frame.payload != nil, frame.progress > 0.05 else { return 0 }
        let fullFoldDuration = reduceMotion ? 0.14 : 0.28
        return fullFoldDuration * Double(min(1, max(0.35, frame.progress)))
    }

    mutating func request(_ next: PiriWorkspacePayload?, at now: TimeInterval, reduceMotion: Bool,
                          fastDismiss: Bool = false) -> Frame {
        desired = next
        pendingFastDismiss = next == nil && fastDismiss
        self.reduceMotion = reduceMotion
        return frame(at: now)
    }

    mutating func frame(at now: TimeInterval) -> Frame {
        settle(at: now)
        let next = desired
        if let next {
            if mounted?.identity != next.identity {
                disclosureStartedAt = nil
                disclosureDeadline = nil
                disclosureHeightCorrection = PiriPanelMotion(value: 0)
            }
            switch (mounted, next) {
            case (.transcript(let old)?, .transcript(let text)) where old == text: break
            case (_, .transcript(let text)) where !text.isEmpty: setWidth(Self.transcriptWidth(text), at: now)
            default: setWidth(replyWidth, at: now)
            }
            mounted = next
        }
        if (spring.target == 1) != (next != nil) {
            let profile: PiriPanelMotion.Profile
            if next == nil && pendingFastDismiss {
                profile = .workspaceDismiss
            } else if case .reply? = mounted?.identity {
                profile = .reply
            } else {
                profile = .workspace
            }
            pendingFastDismiss = false
            spring = spring.retarget(visible: next != nil, at: now, reduceMotion: reduceMotion, profile: profile)
        }
        guard let mounted else { return .hidden }
        let sample = spring.sample(at: now)
        let height = CGFloat(heightMotion.sample(at: now).position + disclosureHeightCorrection.sample(at: now).position)
        let width = CGFloat(widthMotion.sample(at: now).position)
        return Frame(sample: sample, payload: mounted, isCurrent: spring.target == 1,
                     height: min(Self.maximumHeight, max(Self.compactHeight, height)),
                     width: width, targetWidth: CGFloat(widthMotion.target))
    }

    private mutating func setWidth(_ width: CGFloat, at now: TimeInterval) {
        guard widthMotion.target != width else { return }
        widthMotion = spring.sample(at: now).position < 0.03 ? PiriPanelMotion(value: width)
            : widthMotion.resize(to: width, at: now, reduceMotion: reduceMotion, profile: .cardWidth)
    }

    private mutating func settle(at now: TimeInterval) {
        if let deadline = disclosureDeadline, now >= deadline {
            disclosureStartedAt = nil
            disclosureDeadline = nil
            disclosureHeightCorrection = PiriPanelMotion(value: 0)
        }
        if let end = heightMotion.end, end <= now { heightMotion = PiriPanelMotion(value: heightMotion.target) }
        if let end = widthMotion.end, reduceMotion || end <= now { widthMotion = PiriPanelMotion(value: widthMotion.target) }
        if let end = spring.end, end <= now {
            let visible = spring.target == 1
            spring = PiriPanelMotion(visible: visible)
            if !visible {
                mounted = nil
                heightMotion = PiriPanelMotion(value: Double(Self.compactHeight))
                widthMotion = PiriPanelMotion(value: Double(replyWidth))
                disclosureStartedAt = nil
                disclosureDeadline = nil
                disclosureHeightCorrection = PiriPanelMotion(value: 0)
            }
        }
    }
}

extension PiriWorkspaceMotion {
    static func validateReplyDisclosureFixtures() throws {
        let payload = PiriWorkspacePayload.reply(.init(turn: 1, question: "查天气", answer: "未来几天的预报。",
                                                       activity: nil, showsMusicControls: false))
        var motion = Self()
        _ = motion.request(payload, at: 0, reduceMotion: false)
        _ = motion.measure(210, for: payload.identity, at: 0)
        let rest = motion.frame(at: 1)
        motion.beginDisclosure(at: 1)
        let rising = motion.measure(226.25, for: payload.identity, at: 1.08)
        let halfway = motion.measure(248.5, for: payload.identity, at: 1.15)
        motion.beginDisclosure(at: 1.16)
        let reversing = motion.measure(238.75, for: payload.identity, at: 1.21)
        let collapsed = motion.measure(210, for: payload.identity, at: 1.52)
        let complete = motion.frame(at: 1.70)
        guard rising.height == 226.25, halfway.height == 248.5, reversing.height == 238.75,
              collapsed.height == rest.height, complete.height == rest.height, !motion.needsFrames,
              complete.payload == payload, complete.acceptsInput else {
            throw ReplyMotionFixtureError("The reply shell must use the content's currently revealed height through a disclosure reversal.")
        }

        var above = PiriOrbPlacement.Layout()
        above.opensAbove = true
        above.orbCenter.y = 440
        let below = PiriOrbPlacement.Layout()
        guard rest.presentedRect(in: below).minY == halfway.presentedRect(in: below).minY,
              rest.presentedRect(in: above).maxY == halfway.presentedRect(in: above).maxY else {
            throw ReplyMotionFixtureError("Disclosure must hold the edge closest to the orb for both reply placements.")
        }

        _ = motion.measure(280, for: payload.identity, at: 2)
        let growing = motion.frame(at: 2.05)
        motion.beginDisclosure(at: 2.05)
        let handoff = motion.frame(at: 2.05)
        guard abs(growing.height - handoff.height) < 0.000001, handoff.payload == payload else {
            throw ReplyMotionFixtureError("Disclosure must preserve the currently painted height when the reply is still growing.")
        }

        // Verify the safety net: a large immediate jump right at disclosure start glides smoothly instead of snapping.
        var jumpMotion = Self()
        _ = jumpMotion.request(payload, at: 0, reduceMotion: false)
        _ = jumpMotion.measure(190, for: payload.identity, at: 0)
        _ = jumpMotion.frame(at: 1)
        jumpMotion.beginDisclosure(at: 1)
        let jumped = jumpMotion.measure(320, for: payload.identity, at: 1.01)
        let midGlide = jumpMotion.frame(at: 1.12)
        let settledGlide = jumpMotion.frame(at: 1.60)
        guard jumped.height < 210, midGlide.height > jumped.height, midGlide.height < 320,
              settledGlide.height == 320, !jumpMotion.needsFrames else {
            throw ReplyMotionFixtureError("A one-shot large height jump during disclosure must glide smoothly instead of snapping.")
        }
    }

    static func validateReplyRetractionFixtures() throws {
        let payload = PiriWorkspacePayload.reply(.init(turn: 1, question: "结果？", answer: "保留这个回复。",
                                                       activity: nil, showsMusicControls: false))
        for reduceMotion in [false, true] {
            var motion = Self()
            _ = motion.request(payload, at: 0, reduceMotion: reduceMotion)
            _ = motion.measure(230, for: payload.identity, at: 0)
            let opened = motion.frame(at: 1)
            _ = motion.request(nil, at: 1, reduceMotion: reduceMotion)
            let returnTime = reduceMotion ? 1.07 : 1.16
            let folding = motion.frame(at: returnTime)
            for opensAbove in [false, true] {
                var layout = PiriOrbPlacement.Layout()
                layout.opensAbove = opensAbove
                let transform = PiriWorkspaceTransform(rect: folding.presentedRect(in: layout), orb: layout.orbCenter,
                                                       progress: reduceMotion ? 1 : folding.progress,
                                                       identity: folding.payload?.identity)
                let center = CGPoint(x: transform.paintedRect.midX, y: transform.paintedRect.midY)
                let clippedCorner = CGPoint(x: transform.paintedRect.minX + 1, y: transform.paintedRect.minY + 1)
                guard transform.contains(center, cornerRadius: Self.cornerRadius),
                      !transform.contains(clippedCorner, cornerRadius: Self.cornerRadius),
                      reduceMotion || transform.paintedRect.height < opened.presentedRect(in: layout).height else {
                    throw ReplyMotionFixtureError("Hover must follow the painted glass, including its rounded corners.")
                }
            }

            let reversing = motion.request(payload, at: returnTime, reduceMotion: reduceMotion)
            let expanded = motion.frame(at: 2)
            guard folding.progress > 0.055, folding.progress < opened.progress, !folding.acceptsInput,
                  abs(reversing.sample.position - folding.sample.position) < 0.000001,
                  abs(reversing.sample.velocity - folding.sample.velocity) < 0.000001,
                  reversing.height == folding.height,
                  reversing.payload == folding.payload, expanded.payload == payload, expanded.acceptsInput,
                  expanded.height == opened.height, expanded.progress == 1 else {
                throw ReplyMotionFixtureError("Hover reversal must keep the same reply and resume at the current geometry and velocity.")
            }

            _ = motion.request(nil, at: 2, reduceMotion: reduceMotion)
            guard motion.frame(at: 3) == .hidden, !motion.needsFrames else {
                throw ReplyMotionFixtureError("A reply must unmount once automatic retraction completes.")
            }
        }

        // Verify two-stage manual dismiss even on a tall 360pt component card:
        // 1) Geometrically collapses all the way into the orb's circular silhouette (never stalling at half-height).
        // 2) Temporally finishes collapsing to .hidden BEFORE the orb moves from 1.0.
        let tallLayout = PiriOrbPlacement.Layout()
        let tallRect = tallLayout.workspaceRect(height: 360)
        let collapsedTransform = PiriWorkspaceTransform(rect: tallRect, orb: tallLayout.orbCenter,
                                                        progress: 0, identity: payload.identity)
        var dismissWorkspace = Self()
        _ = dismissWorkspace.request(payload, at: 0, reduceMotion: false)
        _ = dismissWorkspace.measure(360, for: payload.identity, at: 0)
        _ = dismissWorkspace.frame(at: 1)
        let startedFold = dismissWorkspace.request(nil, at: 1, reduceMotion: false, fastDismiss: true)
        let orbDelay = Self.orbDismissDelay(for: startedFold, composerRetracting: false, reduceMotion: false)
        let orbMotion = PiriPanelMotion(visible: true).retarget(visible: false, at: 1, reduceMotion: false,
                                                                firstFrameDelay: orbDelay)
        let midFoldWorkspace = dismissWorkspace.frame(at: 1.14)
        let midFoldOrb = orbMotion.sample(at: 1.14)
        let handoffWorkspace = dismissWorkspace.frame(at: 1 + orbDelay)
        let handoffOrb = orbMotion.sample(at: 1 + orbDelay)
        let lateOrb = orbMotion.sample(at: 1.42)
        let emptyDelay = Self.orbDismissDelay(for: .hidden, composerRetracting: false, reduceMotion: false)
        let orbDiameter = PiriOrbPlacement.orbRadius * 2
        guard collapsedTransform.paintedRect.width < orbDiameter,
              collapsedTransform.paintedRect.height < orbDiameter,
              abs(collapsedTransform.cornerRadius - collapsedTransform.paintedRect.width / 2) < 0.01,
              abs(collapsedTransform.paintedRect.midX - tallLayout.orbCenter.x) < 0.01,
              abs(collapsedTransform.paintedRect.midY - tallLayout.orbCenter.y) < 0.01,
              orbDelay >= 0.28, midFoldWorkspace.progress < 0.7, midFoldOrb.position == 1,
              handoffWorkspace == .hidden, handoffOrb.position == 1,
              lateOrb.position > 0, lateOrb.position < 1,
              orbMotion.sample(at: 1.75).position == 0, emptyDelay == 0 else {
            throw ReplyMotionFixtureError("Tall component cards must collapse 100% into the orb before the orb begins vanishing.")
        }

        // Verify composer pill retracts into the orb before the orb dissolves and can reverse if re-summoned.
        var composerMotion = PiriComposerMotion()
        composerMotion.retarget(from: .dormant, to: .typing, workspace: .hidden, at: 5, reduceMotion: false)
        let draft = PiriWorkspacePayload.composer(.init(text: "hi", attachment: nil, notice: nil,
                                                        canSubmit: true, isListening: false, isVoiceReady: false))
        var composerWorkspace = Self()
        let mountedDraft = composerWorkspace.request(draft, at: 5, reduceMotion: false)
        let retracted = composerMotion.retargetForDismiss(from: .typing, workspace: mountedDraft, at: 6, reduceMotion: false)
        let midRetract = composerMotion.frame(at: 6.12)
        composerMotion.retarget(from: .typing, to: .typing, workspace: mountedDraft, at: 6.12, reduceMotion: false)
        let reversedComposer = composerMotion.frame(at: 6.12)
        guard retracted, midRetract.connectsGlass, midRetract.voiceAmount > 0, midRetract.voiceAmount < 1,
              abs(reversedComposer.voiceAmount - midRetract.voiceAmount) < 0.000001 else {
            throw ReplyMotionFixtureError("Dismissing from typing must retract the capsule into the orb and support mid-flight reversal.")
        }
    }

    private struct ReplyMotionFixtureError: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func validateTranscriptCapsuleFixtures() throws {
        struct Failure: LocalizedError {
            let errorDescription: String?
            init(_ description: String) { errorDescription = description }
        }

        let layout = PiriOrbPlacement.Layout()
        let short = "你好"
        let medium = "请看看周六的天气"
        let long = String(repeating: "如果下雨请提醒我带伞", count: 6)
        var motion = Self()
        _ = motion.request(.transcript(short), at: 0, reduceMotion: false)
        let initial = motion.frame(at: 0.40)
        let retargeted = motion.request(.transcript(medium), at: 0.40, reduceMotion: false)
        let widening = motion.frame(at: 0.49)
        _ = motion.request(.transcript(long), at: 0.58, reduceMotion: false)
        _ = motion.measure(74, for: .transcript, at: 0.58)
        let leadingWidth = motion.frame(at: 0.64)
        let wrapping = motion.frame(at: 0.77)
        let wrapped = motion.frame(at: 1.30)
        let full = layout.workspaceRect(height: compactHeight)
        guard initial.width < full.width / 2, retargeted.width == initial.width,
              initial.width < widening.width, widening.width < retargeted.targetWidth,
              widening.contentWidth(in: layout) == retargeted.targetWidth,
              initial.presentedRect(in: layout).midX == full.midX,
              abs(widening.presentedRect(in: layout).midX - full.midX) < 0.0001,
              leadingWidth.height == compactHeight, leadingWidth.width > widening.width,
              wrapping.width > full.width - 15,
              compactHeight < wrapping.height, wrapping.height < wrapped.height,
              wrapped.presentedRect(in: layout).minY == full.minY, wrapped.height == 74 else {
            throw Failure("Live transcription must grow around one center and lead the first wrap with its width.")
        }

        var progressive = Self()
        let almostFull = (1...40).map { String(repeating: "你", count: $0) }
            .last { Self.transcriptWidth($0) < full.width } ?? ""
        _ = progressive.request(.transcript(almostFull), at: 0, reduceMotion: false)
        _ = progressive.measure(48, for: .transcript, at: 0)
        let beforeWrap = progressive.frame(at: 0.40)
        _ = progressive.request(.transcript(long), at: 0.50, reduceMotion: false)
        _ = progressive.measure(70, for: .transcript, at: 0.50)
        let firstLineReveal = progressive.frame(at: 0.62)
        guard beforeWrap.width < full.width, beforeWrap.width > full.width - 12,
              firstLineReveal.width > full.width - 3, firstLineReveal.height > 55 else {
            throw Failure("Late line wrap: \(beforeWrap.width) → \(firstLineReveal.width) × \(firstLineReveal.height), expected \(full.width).")
        }

        let reply = PiriWorkspacePayload.reply(.init(turn: 1, question: short, answer: "你好！", activity: nil,
                                                      showsMusicControls: false))
        let handoff = motion.request(reply, at: 1.40, reduceMotion: false)
        guard handoff.payload == reply else { throw Failure("First delta was hidden behind a transcript timer.") }

        var small = layout
        small.workspaceWidth = 74
        _ = motion.request(.transcript(short), at: 4, reduceMotion: true)
        let reduced = motion.request(.transcript(long), at: 4.10, reduceMotion: true)
        guard reduced.width == full.width, reduced.presentedRect(in: small).width == small.workspaceWidth,
              reduced.contentWidth(in: small) == small.workspaceWidth, !motion.needsFrames else {
            throw Failure("Reduce Motion and small screens must take the fitted width immediately and keep it in bounds.")
        }
    }

}

/// Retains the sampled position when an orb changes direction part way through a handoff.
struct PiriComposerMotion {
    struct Frame: Equatable {
        let voiceAmount: CGFloat
        let velocity: CGFloat
        let connectsGlass: Bool
        let composerHeight: CGFloat

        static let voice = Self(voiceAmount: 1, velocity: 0, connectsGlass: false, composerHeight: PiriWorkspaceMotion.compactHeight)
    }

    private var motion = PiriPanelMotion(visible: true)
    private var connectsGlass = false
    private var composerHeight = PiriWorkspaceMotion.compactHeight

    var needsFrames: Bool { motion.end != nil }

    mutating func retarget(from previous: PiriPhase, to phase: PiriPhase, workspace: PiriWorkspaceMotion.Frame,
                           at now: TimeInterval, reduceMotion: Bool) {
        guard phase.isVisible else { return }
        let toVoice = phase != .typing
        let alreadyAtTarget = (motion.target == 1) == toVoice && motion.end == nil
        guard !alreadyAtTarget else { return }
        guard previous.isVisible || motion.end != nil, !reduceMotion else {
            motion = PiriPanelMotion(visible: toVoice)
            connectsGlass = false
            return
        }
        if workspace.payload?.identity == .composer { composerHeight = workspace.height }
        else if !needsFrames { composerHeight = PiriWorkspaceMotion.compactHeight }
        // Only a mode switch collects the glass. Submission keeps the workspace in place.
        connectsGlass = phase == .listening || phase == .typing
        // Mounting the composer glass & text field for the first time takes ~1 frame;
        // a 1-frame start delay keeps the opening Bezier arc from jumping ahead on frame 1.
        let mountDelay: TimeInterval = (!toVoice && workspace.payload == nil) ? (1.0 / 60.0) : 0
        motion = motion.retarget(visible: toVoice, at: now, reduceMotion: false,
                                 firstFrameDelay: mountDelay, profile: .composer)
    }

    /// Folds an open typing capsule back into the floating round orb before the orb dissolves.
    @discardableResult
    mutating func retargetForDismiss(from previous: PiriPhase, workspace: PiriWorkspaceMotion.Frame,
                                     at now: TimeInterval, reduceMotion: Bool) -> Bool {
        let isComposerOpen = previous == .typing || workspace.payload?.identity == .composer
        let currentVoice = motion.sample(at: now).position
        guard isComposerOpen, !reduceMotion, currentVoice < 0.94 else { return false }
        if workspace.payload?.identity == .composer { composerHeight = workspace.height }
        connectsGlass = true
        motion = motion.retarget(visible: true, at: now, reduceMotion: false, profile: .composerDismiss)
        return true
    }

    mutating func frame(at now: TimeInterval) -> Frame {
        if let end = motion.end, now >= end {
            motion = PiriPanelMotion(value: motion.target)
            connectsGlass = false
        }
        let sample = motion.sample(at: now)
        return Frame(voiceAmount: CGFloat(min(1, max(0, sample.position))),
                     velocity: CGFloat(sample.velocity),
                     connectsGlass: connectsGlass,
                     composerHeight: composerHeight)
    }
}

@MainActor
final class PiriPanelPresentation: ObservableObject {
    struct Frame: Equatable {
        let progress: CGFloat
        var composer: PiriComposerMotion.Frame = .voice

        static let hidden = Self(progress: 0)
    }

    @Published var frame = Frame.hidden
    @Published var workspace = PiriWorkspaceMotion.Frame.hidden
    @Published var backdropStyle = PiriBackdropStyle.cuetDefault
    @Published var placement = PiriOrbPlacement.Layout()
    var lastVisiblePhase: PiriPhase = .dormant
}

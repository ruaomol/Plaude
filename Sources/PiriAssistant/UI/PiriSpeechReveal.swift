import QuartzCore
import SwiftUI

/// Keeps the original optical reveal time of each still-visible grapheme across speech recognition
/// and streaming reply updates, calibrated to Claude Duet's calm ink-focusing aesthetic.
struct PiriSpeechReveal: Equatable {
    enum Role { case speech, reply }
    struct Input: Equatable {
        let text: String
        let confirmedPrefix: String
        let animates: Bool
        var role: Role = .speech
    }

    struct Mark: Equatable, TextAttribute {
        static let duration: TimeInterval = 0.32
        let offset: Int
        let startsAt: TimeInterval

        var deadline: TimeInterval { startsAt + Self.duration }

        func softness(at now: TimeInterval) -> CGFloat {
            1 - CuetMotion.easeOutExpoCurve(age(at: now))
        }

        func rise(at now: TimeInterval) -> CGFloat { 3 * softness(at: now) }

        private func age(at now: TimeInterval) -> CGFloat {
            min(1, max(0, CGFloat((now - startsAt) / Self.duration)))
        }
    }

    private(set) var input = Input(text: "", confirmedPrefix: "", animates: false)
    private(set) var marks: [Mark] = []
    var deadline: TimeInterval? { marks.map(\.deadline).max() }

    func hasActiveMarks(at now: TimeInterval) -> Bool {
        deadline.map { $0 > now } ?? false
    }

    func presenting(_ input: Input, at now: TimeInterval) -> Self {
        if self.input == input { return self }
        var updated = self
        updated.update(input, at: now)
        return updated
    }

    mutating func update(_ next: Input, at now: TimeInterval) {
        guard next != input else { return }
        let previousText = input.text
        input = next
        guard !next.text.isEmpty else {
            marks.removeAll()
            return
        }

        let previous = Array(previousText)
        let current = Array(next.text)
        let commonStart = zip(previous, current).prefix(while: { $0.0 == $0.1 }).count
        let commonEnd = zip(previous.dropFirst(commonStart).reversed(), current.dropFirst(commonStart).reversed())
            .prefix(while: { $0.0 == $0.1 }).count
        let changedEnd = current.count - commonEnd

        // Preserve still-in-flight marks for untouched characters, even when `animates` transitions
        // from true -> false as speech settles into `.thinking` or a reply finishes streaming.
        var nextMarks = marks.compactMap { mark -> Mark? in
            guard now < mark.deadline else { return nil }
            let offset: Int
            if mark.offset < commonStart { offset = mark.offset }
            else if mark.offset >= previous.count - commonEnd { offset = mark.offset + current.count - previous.count }
            else { return nil }
            guard offset >= 0, offset < current.count else { return nil }
            return Mark(offset: offset, startsAt: mark.startsAt)
        }

        guard next.animates else {
            // Only keep settling marks if the settled text actually continues the same utterance/reply.
            if commonStart == 0 && commonEnd == 0 && !previous.isEmpty {
                marks.removeAll()
            } else {
                marks = nextMarks.sorted { $0.offset < $1.offset }
            }
            return
        }

        // Never queue the actual text. Only shade the most recent revision.
        // A saved typed prefix is already inked when dictation starts.
        let stable = previous.isEmpty && next.text.hasPrefix(next.confirmedPrefix)
            ? next.confirmedPrefix.count : 0
        let begin = max(commonStart, stable, changedEnd - 48)
        if begin < changedEnd {
            let delta = String(current[begin..<changedEnd])
            var wordStarts = Set<String.Index>()
            if next.role == .reply {
                delta.enumerateSubstrings(in: delta.startIndex..., options: [.byWords, .substringNotRequired]) { _, range, _, _ in
                    wordStarts.insert(range.lowerBound)
                }
            }
            var beat = -1
            for (offset, index) in delta.indices.enumerated() where !delta[index].isWhitespace {
                if beat < 0 || next.role == .speech || wordStarts.contains(index) { beat += 1 }
                let delay = min(0.16, Double(beat) * (next.role == .speech ? 0.028 : 0.040))
                nextMarks.append(Mark(offset: begin + offset, startsAt: now + delay))
            }
        }
        marks = nextMarks.sorted { $0.offset < $1.offset }
    }

    func textWithMarks() -> Text {
        var text = Text(verbatim: "")
        var start = input.text.startIndex
        var offset = 0
        for mark in marks {
            let markedStart = input.text.index(start, offsetBy: mark.offset - offset)
            let end = input.text.index(after: markedStart)
            let settled = Text(verbatim: String(input.text[start..<markedStart]))
            let newest = Text(verbatim: String(input.text[markedStart..<end])).customAttribute(mark)
            text = Text("\(text)\(settled)\(newest)")
            start = end
            offset = mark.offset + 1
        }
        return Text("\(text)\(Text(verbatim: String(input.text[start...])))")
    }
}

struct PiriSpeechRevealText: View {
    let reveal: PiriSpeechReveal
    @ViewState private var finishedDeadline: TimeInterval?

    var body: some View {
        let deadline = reveal.deadline
        let playing = deadline.map { $0 != finishedDeadline && $0 > CACurrentMediaTime() } ?? false
        let text = playing ? reveal.textWithMarks() : Text(verbatim: reveal.input.text)
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !playing)) { _ in
            if #available(macOS 15, *) { text.textRenderer(SpeechTailRenderer(now: playing ? CACurrentMediaTime() : 0)) } else { text }
        }
        .accessibilityLabel(Text(verbatim: reveal.input.text))
        .task(id: deadline) {
            guard let deadline, playing else { return }
            do { try await Task.sleep(for: .seconds(max(0, deadline - CACurrentMediaTime()))) }
            catch { return }
            finishedDeadline = deadline
        }
    }
}

struct SpeechTailRenderer: TextRenderer {
    let now: TimeInterval

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                guard let mark = run[PiriSpeechReveal.Mark.self], now < mark.deadline else {
                    context.draw(run)
                    continue
                }
                let softness = mark.softness(at: now)
                var ink = context
                ink.opacity *= 1 - softness
                ink.translateBy(x: 0, y: mark.rise(at: now))
                if softness > 0.01 { ink.addFilter(.blur(radius: 2 * softness)) }
                ink.draw(run)
            }
        }
    }
}

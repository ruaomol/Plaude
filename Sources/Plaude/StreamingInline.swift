import SwiftUI

/// The reference fades each newly received text delta from 0 to 1 over 400 ms, linearly.
/// Existing text keeps its opacity while Markdown is reparsed. Nothing is generated or delayed.
struct StreamingInline: View {
    let text: String
    let streaming: Bool
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var previous = ""
    @ViewState private var spans: [DeltaSpan] = []
    @ViewState private var animating = false
    private struct DeltaSpan { var count: Int; let born: TimeInterval }
    var body: some View {
        let attributed = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        let plain = String(attributed.characters)
        Group {
            if #available(macOS 15, *), (streaming || animating) && !reduceMotion {
                let value = composed(attributed)
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !animating)) { context in
                    value.textRenderer(DeltaFadeRenderer(now: context.date.timeIntervalSinceReferenceDate))
                }
            } else { Text(attributed) }
        }.task(id: plain) {
            guard !reduceMotion && (streaming || animating) else {
                previous = plain; spans = [.init(count: plain.count, born: 0)]; animating = false
                return
            }
            update(plain)
            animating = true
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { animating = false }
        }
    }
    private func update(_ plain: String) {
        guard plain != previous else { return }
        let now = Date().timeIntervalSinceReferenceDate
        spans = projected(plain, now: now); previous = plain
    }
    private func projected(_ plain: String, now: TimeInterval) -> [DeltaSpan] {
        let common = zip(previous, plain).prefix(while: { $0 == $1 }).count
        var kept: [DeltaSpan] = [], remaining = common
        for span in spans where remaining > 0 {
            let count = min(span.count, remaining)
            kept.append(.init(count: count, born: span.born)); remaining -= count
        }
        let fresh = plain.count - common
        if fresh > 0 { kept.append(.init(count: fresh, born: now)) }
        // Coalesce settled deltas; the number of active runs stays bounded by the last 400 ms.
        var merged: [DeltaSpan] = []
        for span in kept {
            if let last = merged.last, last.born < now - 0.4, span.born < now - 0.4 {
                merged[merged.count - 1].count += span.count
            } else { merged.append(span) }
        }
        return merged
    }
    @available(macOS 15, *) private func composed(_ attributed: AttributedString) -> Text {
        let plain = String(attributed.characters)
        let current = previous == plain ? spans : projected(plain, now: Date().timeIntervalSinceReferenceDate)
        var result = Text(""), start = attributed.startIndex
        for span in current {
            let end = attributed.characters.index(start, offsetBy: span.count, limitedBy: attributed.endIndex) ?? attributed.endIndex
            result = result + Text(AttributedString(attributed[start..<end])).customAttribute(DeltaBorn(value: span.born))
            start = end
        }
        return result
    }
}

@available(macOS 15, *) private struct DeltaBorn: TextAttribute { let value: TimeInterval }
@available(macOS 15, *) private struct DeltaFadeRenderer: TextRenderer {
    let now: TimeInterval
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            for run in line {
                var drawing = context
                if let born = run[DeltaBorn.self] { drawing.opacity *= min(1, max(0, (now - born.value) / 0.4)) }
                drawing.draw(run)
            }
        }
    }
}

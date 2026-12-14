import SwiftUI

struct PiriWorldTimeReplyCard: View {
    let value: PiriWorldTimeReply
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                CuetCardHeading(symbol: "clock", title: value.isConversion ? "换算时间" : "当地时间")
                PiriReplyCopyButton(text: value.text, label: "复制时间")
            }

            CuetCardRows {
                Text(value.zone)
                    .font(CuetFont.sans(11.5, weight: .medium))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
                Text(value.time)
                    .font(CuetFont.serif(32, weight: .regular))
                    .foregroundStyle(palette.ink)
                    .monospacedDigit()
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.24), value: value.time)
                    .accessibilityLabel("时间 \(value.time)")
                Text("\(value.date)  ·  UTC\(value.offset)")
                    .font(CuetFont.sans(11.5))
                    .monospacedDigit()
                    .foregroundStyle(palette.inkSecondary)
                    .plaudeSelectableText()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
    }
}

struct PiriDefinitionReplyCard: View {
    let value: PiriDefinitionReply
    @ViewState private var expanded = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        let preview = value.preview
        let canExpand = preview != value.definition

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                CuetCardHeading(symbol: "character.book.closed", title: "macOS 词典")
                PiriReplyCopyButton(text: value.text, label: "复制词条")
            }

            Text(value.term)
                .font(CuetFont.serif(20, weight: .semibold))
                .foregroundStyle(palette.ink)
                .plaudeSelectableText()

            CuetCardRows {
                if canExpand {
                    PiriReplyDisclosureRegion(expanded: expanded) {
                        Text(verbatim: value.definition)
                            .plaudeSelectableText()
                            .accessibilityLabel(expanded ? value.definition : preview)
                    } preview: {
                        Text(verbatim: preview)
                    }
                    .font(CuetFont.sans(12.5))
                    .foregroundStyle(palette.ink)
                    .lineSpacing(3.5)
                    PiriReplyDisclosure(expanded: expanded, summary: "展开完整释义") { expanded.toggle() }
                        .padding(.top, 2)
                } else {
                    Text(verbatim: value.definition)
                        .font(CuetFont.sans(12.5))
                        .foregroundStyle(palette.ink)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .plaudeSelectableText()
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
        .onChange(of: value) { _, _ in expanded = false }
    }
}

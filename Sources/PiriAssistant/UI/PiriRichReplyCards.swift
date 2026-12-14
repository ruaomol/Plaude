import AppKit
import SwiftUI

struct PiriFilesReplyCard: View {
    let value: PiriReplyCard.Files
    @ViewState private var expanded = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue

    private let previewCount = 3

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                CuetCardHeading(symbol: "folder", title: value.title, detail: value.detail)
                Text("\(value.items.count) 项")
                    .font(CuetFont.sans(12)).monospacedDigit().fixedSize()
                    .foregroundStyle(palette.inkMuted)
            }

            CuetCardRows {
                ForEach(Array(value.items.prefix(previewCount).enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Rectangle().fill(palette.divider).frame(height: 0.5) }
                    fileRow(item)
                }

                if value.items.count > previewCount {
                    VStack(alignment: .leading, spacing: 0) {
                        Rectangle().fill(palette.divider).frame(height: 0.5).padding(.bottom, 4)
                        PiriReplyDisclosure(expanded: expanded, summary: "显示全部 \(value.items.count) 项") {
                            expanded.toggle()
                        }
                        PiriReplyDisclosureRegion(expanded: expanded) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(Array(value.items.dropFirst(previewCount).enumerated()), id: \.element.id) { index, item in
                                    if index > 0 { Rectangle().fill(palette.divider).frame(height: 0.5) }
                                    fileRow(item)
                                }
                                if value.hasMore { moreResults.padding(.top, 4) }
                            }
                            .padding(.top, 4)
                        }
                    }
                } else if value.hasMore {
                    moreResults.padding(.top, 4)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
    }

    private func fileRow(_ item: PiriReplyCard.Files.Item) -> some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        return HStack(spacing: 8) {
            Button {
                playSoundCue(.messageTap, 0.84)
                NSWorkspace.shared.activateFileViewerSelecting([item.url])
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: item.isDirectory ? "folder" : "doc")
                        .font(.system(size: 15)).foregroundStyle(palette.inkSecondary)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(item.url.lastPathComponent)
                            .font(CuetFont.sans(13.5, weight: .medium))
                            .foregroundStyle(palette.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(item.url.deletingLastPathComponent().path)
                            .font(CuetFont.sans(11.5))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(palette.inkMuted)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.985))
            .accessibilityLabel("在访达中显示 \(item.url.lastPathComponent)")
            .help("在访达中显示 · \(item.url.path)")

            PiriReplyCopyButton(text: item.url.path, label: "复制路径")
        }
    }

    private var moreResults: some View {
        Text("还有更多结果，可以缩小搜索范围。")
            .font(CuetFont.sans(10.5))
            .foregroundStyle(CuetPalette.resolve(isDark: colorScheme == .dark).inkMuted)
    }
}

struct PiriCalculationReplyCard: View {
    let value: PiriReplyCard.Calculation
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                CuetCardHeading(symbol: value.kind.symbol, title: value.kind.title)
                PiriReplyCopyButton(text: value.output, label: "复制结果")
            }

            CuetCardRows {
                Text(value.input)
                    .font(CuetFont.mono(11.5))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(2)
                    .plaudeSelectableText()
                Text(value.output)
                    .font(CuetFont.serif(28, weight: .regular))
                    .foregroundStyle(palette.ink)
                    .monospacedDigit()
                    .minimumScaleFactor(0.55)
                    .lineLimit(1)
                    .plaudeSelectableText()
            }
            .contextMenu {
                Button("复制完整等式") {
                    NSPasteboard.general.clearContents()
                    let ok = NSPasteboard.general.setString(value.equation, forType: .string)
                    playSoundCue(ok ? .copy : .failure, ok ? 0.85 : 0.75)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .piriReplyInset()
        .accessibilityElement(children: .contain)
    }
}

struct PiriReplyDisclosure: View {
    let expanded: Bool
    let summary: String
    let action: () -> Void
    @ViewState private var hovering = false
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriBeginReplyDisclosure) private var beginReplyDisclosure
    @Environment(\.piriReplySoundCue) private var playSoundCue

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button {
            let opening = !expanded
            beginReplyDisclosure()
            playSoundCue(opening ? .panelExpand : .panelCollapse, opening ? 0.72 : 0.68)
            withAnimation(reduceMotion ? nil : PiriReplyDisclosureRegionMotion.animation) {
                action()
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: expanded && reduceMotion ? "chevron.up" : "chevron.down")
                    .rotationEffect(.degrees(expanded && !reduceMotion ? 180 : 0))
                    .frame(width: 10)
                    .animation(reduceMotion ? nil : PiriReplyDisclosureRegionMotion.animation, value: expanded)
                    .accessibilityHidden(true)
                Text(expanded ? "收起" : summary)
                    .lineLimit(1)
                    .contentTransition(reduceMotion ? .identity : .opacity)
                    .animation(reduceMotion ? nil : CuetMotion.out(duration: 0.22), value: expanded)
                Spacer(minLength: 0)
            }
            .font(CuetFont.sans(11.5, weight: .medium))
            .foregroundStyle(hovering ? palette.ink : palette.inkMuted)
            .padding(.horizontal, 6)
            .frame(minHeight: 24)
            .background(hovering ? palette.selected : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : CuetMotion.hover, value: hovering)
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.98))
        .onHover { hovering = $0 }
    }
}

enum PiriReplyDisclosureRegionMotion {
    static let animation = CuetMotion.out(duration: PiriWorkspaceMotion.disclosureDuration)
}

private struct PiriBeginReplyDisclosureKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private struct PiriReplySoundCueKey: EnvironmentKey {
    static let defaultValue: (PiriEarcon, Double) -> Void = { _, _ in }
}

extension EnvironmentValues {
    var piriBeginReplyDisclosure: () -> Void {
        get { self[PiriBeginReplyDisclosureKey.self] }
        set { self[PiriBeginReplyDisclosureKey.self] = newValue }
    }

    var piriReplySoundCue: (PiriEarcon, Double) -> Void {
        get { self[PiriReplySoundCueKey.self] }
        set { self[PiriReplySoundCueKey.self] = newValue }
    }
}

/// Reveals one mounted body along its lower edge with true frame-by-frame Animatable interpolation,
/// soft optical focus, subtle vertical glide, and feathered edge clipping during transitions.
struct PiriReplyDisclosureRegion<Content: View, Preview: View>: View {
    private let expanded: Bool
    private let content: Content
    private let preview: Preview
    private let hasPreview: Bool
    @CuetReducedMotion private var reduceMotion

    init(expanded: Bool, @ViewBuilder content: () -> Content, @ViewBuilder preview: () -> Preview) {
        self.expanded = expanded
        self.content = content()
        self.preview = preview()
        hasPreview = true
    }

    init(expanded: Bool, @ViewBuilder content: () -> Content) where Preview == EmptyView {
        self.expanded = expanded
        self.content = content()
        preview = EmptyView()
        hasPreview = false
    }

    var body: some View {
        PiriDisclosureRevealHost(
            progress: expanded ? 1 : 0,
            hasPreview: hasPreview,
            reduceMotion: reduceMotion,
            content: content,
            preview: preview
        )
        .contentShape(.interaction, Rectangle())
        .allowsHitTesting(expanded || hasPreview)
        .accessibilityHidden(!expanded && !hasPreview)
        .animation(reduceMotion ? nil : PiriReplyDisclosureRegionMotion.animation, value: expanded)
    }
}

/// Animatable host ensures SwiftUI evaluates interpolated progress on every display frame,
/// driving layout height, opacity, optical blur, vertical glide, and edge feathering in lockstep.
private struct PiriDisclosureRevealHost<Content: View, Preview: View>: View, Animatable {
    var progress: CGFloat
    let hasPreview: Bool
    let reduceMotion: Bool
    let content: Content
    let preview: Preview

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let p = min(max(progress, 0), 1)
        let isAnimating = !reduceMotion && p > 0.001 && p < 0.999
        let reveal = Self.smoothstep(p, from: 0.06, to: 0.76)
        let previewAlpha = reduceMotion ? (p < 0.5 ? 1 : 0) : (1 - Self.smoothstep(p, from: 0.04, to: 0.42))
        let contentAlpha = hasPreview
            ? (reduceMotion ? (p >= 0.5 ? 1 : 0) : Self.smoothstep(p, from: 0.14, to: 0.78))
            : (reduceMotion ? (p > 0.5 ? 1 : 0) : reveal)

        PiriReplyDisclosureLayout(progress: p, hasPreview: hasPreview) {
            VStack(alignment: .leading, spacing: 0) { content }
                .opacity(contentAlpha)
                .offset(y: (reduceMotion || hasPreview) ? 0 : -4 * (1 - reveal))
                .allowsHitTesting(!hasPreview || p >= 0.5)

            if hasPreview {
                VStack(alignment: .leading, spacing: 0) { preview }
                    .opacity(previewAlpha)
                    .allowsHitTesting(p < 0.5)
                    .accessibilityHidden(p >= 0.5)
            }
        }
        .clipped()
        .mask {
            if isAnimating {
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: max(0.55, 0.72 + 0.28 * p)),
                        .init(color: .clear, location: 1)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                Color.black
            }
        }
    }

    private static func smoothstep(_ value: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
        let t = min(1, max(0, (value - start) / max(0.0001, end - start)))
        return t * t * (3 - 2 * t)
    }
}

private struct PiriReplyDisclosureLayout: Layout, Animatable {
    var progress: CGFloat
    let hasPreview: Bool

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        let natural = ProposedViewSize(width: width, height: nil)
        let full = subviews[0].sizeThatFits(natural)
        let minimum = hasPreview ? min(full.height, subviews[1].sizeThatFits(natural).height) : 0
        return CGSize(width: width ?? full.width, height: minimum + (full.height - minimum) * min(max(progress, 0), 1))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let natural = ProposedViewSize(width: bounds.width, height: nil)
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: natural)
        if hasPreview, subviews.count > 1 {
            subviews[1].place(at: bounds.origin, anchor: .topLeading, proposal: natural)
        }
    }
}

struct PiriReplyCopyButton: View {
    let text: String
    let label: String
    var showsTitle = false
    var pasteboard: NSPasteboard = .general
    var onCopy: ((Bool) -> Void)? = nil

    private enum Feedback: Equatable {
        case copied, failed

        var symbol: String { self == .copied ? "checkmark" : "exclamationmark" }
        var title: String { self == .copied ? "已复制" : "复制失败" }
    }

    @ViewState private var feedback: Feedback? = nil
    @ViewState private var hovered = false
    @ViewState private var copyAttempt = 0
    @CuetReducedMotion private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.piriReplySoundCue) private var playSoundCue

    var body: some View {
        let palette = CuetPalette.resolve(isDark: colorScheme == .dark)
        Button {
            pasteboard.clearContents()
            let succeeded = pasteboard.setString(text, forType: .string)
            withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.22)) {
                feedback = succeeded ? .copied : .failed
            }
            copyAttempt += 1
            if let onCopy {
                onCopy(succeeded)
            } else {
                playSoundCue(succeeded ? .copy : .failure, succeeded ? 0.85 : 0.75)
            }
        } label: {
            if showsTitle {
                HStack(spacing: 4) {
                    Image(systemName: feedback?.symbol ?? "doc.on.doc")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(feedback?.title ?? "拷贝")
                        .font(CuetFont.sans(11, weight: .medium))
                        .fixedSize()
                }
                .foregroundStyle(feedback == .copied ? palette.positive : (hovered ? palette.ink : palette.inkSecondary))
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background(
                    feedback == .copied ? palette.positiveSoft : (hovered ? palette.selected : palette.card),
                    in: Capsule(style: .continuous)
                )
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(feedback == .copied ? palette.positive.opacity(0.32) : palette.controlBorder, lineWidth: 0.65)
                }
                .contentShape(Capsule(style: .continuous))
            } else {
                ZStack {
                    CuetConfirmationRipple(trigger: feedback == .copied, color: palette.positive)
                        .frame(width: 22, height: 22)
                    Image(systemName: feedback?.symbol ?? "doc.on.doc")
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(feedback == .copied ? palette.positive : (hovered ? palette.ink : palette.inkMuted))
                }
                .frame(width: 26, height: 26)
                .background(
                    feedback == .copied ? palette.positiveSoft : (hovered ? palette.selected : .clear),
                    in: Circle()
                )
                .contentShape(Circle())
            }
        }
        .buttonStyle(PiriTactileButtonStyle(pressedScale: 0.96))
        .onHover { isHovering in
            withAnimation(reduceMotion ? nil : CuetMotion.hover) { hovered = isHovering }
        }
        .help(feedback?.title ?? label)
        .accessibilityLabel(label)
        .accessibilityValue(feedback?.title ?? "")
        .onChange(of: text) { _, _ in feedback = nil }
        .task(id: copyAttempt) {
            guard feedback != nil else { return }
            do { try await Task.sleep(for: .milliseconds(1150)) } catch { return }
            withAnimation(reduceMotion ? nil : CuetMotion.out(duration: 0.22)) { feedback = nil }
        }
    }
}

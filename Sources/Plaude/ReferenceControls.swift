import SwiftUI
import AppKit

/// Static evidence: CDS Button paint, c6a992d55 CSS and shared-frame $l.
/// The paint moves independently of the label; hover is a 60 ms color change.
struct ReferenceButtonStyle: ButtonStyle {
    enum Kind { case secondary, ghost, primary, brand, positive, contact }
    var kind: Kind = .ghost
    var selected = false
    var expanded = false
    var radius: CGFloat = 6
    var brandColor: Color? = nil
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.modifier(ReferenceControlFeedback(pressed:configuration.isPressed,kind:kind,selected:selected,expanded:expanded,radius:radius,brandColor:brandColor))
    }
}
/// Shared native adapter of CDS $l: only its paint compresses. The label,
/// icon, hit target and layout remain stationary through down/drag/release.
struct ReferenceControlFeedback: ViewModifier {
        let pressed: Bool
        var kind: ReferenceButtonStyle.Kind = .ghost
        var selected = false
        var expanded = false
        var radius: CGFloat = 6
        var brandColor: Color? = nil
        @Environment(\.isEnabled) private var enabled
        @Environment(\.plaudeReduceMotion) private var reduced
        @ViewState private var hovered = false
        func body(content: Content) -> some View {
            content.contentShape(RoundedRectangle(cornerRadius: radius))
                .background { ReferenceButtonPaint(kind: kind, selected: selected, radius: radius, hovered: enabled && hovered, expanded: enabled && expanded, pressed: enabled && pressed, brandColor: brandColor) }
                .opacity(enabled ? 1 : 0.4)
                .environment(\.cdsIconHovered, enabled && (hovered || pressed))
                .onHover { hovered = $0 }
        }
}
private struct ReferenceButtonPaint: View {
    let kind: ReferenceButtonStyle.Kind
    let selected: Bool
    let radius: CGFloat
    let hovered: Bool
    let expanded: Bool
    let pressed: Bool
    var brandColor: Color? = nil
    @Environment(\.plaudeReduceMotion) private var reduced
    @ViewState private var changed = Date.distantPast
    @ViewState private var from: Double = 0
    @ViewState private var settled = true
    @ViewState private var down = false
    private let spring: [Double] = [0, 0.2459, 0.6526, 0.9468, 1.0764, 1.0915, 1.0585, 1.0219, 0.9993, 0.9914, 0.9921, 0.9957, 0.9988, 1.0004, 1]
    private func depth(_ now: Date) -> Double {
        if reduced { return 0 }
        let t = min(1, max(0, now.timeIntervalSince(changed) / (down ? 0.06 : 0.45)))
        if down { return from + (1 - from) * (1 - pow(1 - t, 3)) }
        let i = t * Double(spring.count - 1), lo = Int(i), hi = min(lo + 1, spring.count - 1)
        let progress = spring[lo] + (spring[hi] - spring[lo]) * (i - Double(lo))
        return from * (1 - progress)
    }
    var body: some View {
        GeometryReader { geometry in
            TimelineView(.animation(minimumInterval: 1.0 / 60, paused: settled || reduced)) { time in
                let pressDepth = depth(time.date)
                let inset = min(1.5, max(0.5, geometry.size.height / 32)) * pressDepth
                let contactLift = hovered ? min(1, max(0, 1 - pressDepth)) : 0
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                let brandBase = brandColor ?? Theme.clay
                let brandHover = brandColor?.opacity(0.86) ?? Theme.activity
                shape
                    .fill(kind == .contact ? Theme.surface : selected ? Theme.selected : kind == .positive ? (hovered ? Theme.positiveHover:Theme.positive) : kind == .brand ? (hovered ? brandHover : brandBase) : kind == .primary ? (hovered ? Theme.primaryHover : Theme.primaryFill) : kind == .secondary ? (hovered ? Theme.secondaryHover : Theme.secondaryFill) : expanded ? Theme.selected : Color.clear)
                    .overlay(shape.fill(Theme.hover.opacity(hovered ? kind == .contact ? 0.28 : kind == .ghost ? 1 : 0 : 0)))
                    .overlay(shape.strokeBorder(kind == .contact ? Theme.border.opacity(hovered ? 0.85 : 0.55) : kind == .secondary ? Theme.border : Color.clear, lineWidth: kind == .contact ? 0.5 : 0.6))
                    .shadow(color: .black.opacity(kind == .contact ? 0.008 + 0.027 * contactLift : kind == .secondary ? 0.04 : 0), radius: kind == .contact ? 1 + 7 * contactLift : 1, y: kind == .contact ? 1 + contactLift : 0.5)
                    .scaleEffect(x: max(0.85, 1 - 2 * inset / max(1, geometry.size.width)), y: max(0.85, 1 - 2 * inset / max(1, geometry.size.height)))
                    .animation(reduced ? nil : .easeOut(duration: kind == .contact ? 0.18 : 0.06), value: hovered)
            }
        }.allowsHitTesting(false)
        .onChange(of: pressed) { _, _ in
            let now = Date(); from = depth(now); changed = now; down = pressed; settled = false
        }
        .task(id: changed) {
            try? await Task.sleep(for: .seconds(pressed ? 0.06 : 0.45))
            if !Task.isCancelled { settled = true }
        }
    }
}

struct ReferenceHoverSurface: ViewModifier {
    var radius: CGFloat = 6
    var selected = false
    @ViewState private var hovered = false
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: radius).fill(Theme.text.opacity(selected ? hovered ? 0.15 : 0.1 : hovered ? 0.05 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: radius))
            .onHover { hovered = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.06), value: hovered)
    }
}

struct CodeBranchWorktree: View {
    @EnvironmentObject var store: AppStore
    let branch: String
    @ViewState private var hovered = false
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 5) {
                CDSIcon(symbol: "GitBranch", size: 14)
                Text(branch).lineLimit(1)
            }.foregroundStyle(Theme.quiet).padding(.horizontal, 7).frame(height: 24)
                .modifier(ReferenceHoverSurface()).help("Branch to start from")
            Rectangle().fill(Theme.border).frame(width: 0.5, height: 12).opacity(hovered || focused ? 0 : 1)
            Toggle("worktree", isOn: $store.codeUseWorktree).toggleStyle(.checkbox).controlSize(.small)
                .focused($focused).padding(.horizontal, 7).frame(height: 24)
                .modifier(ReferenceHoverSurface())
                .disabled(store.busy || store.sessionID != nil)
                .help(store.sessionID == nil ? "Work in an isolated copy of the repository" : "当前会话已初始化；新建会话后可选择工作副本")
        }.font(Theme.sans(12))
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.border, lineWidth: 0.6))
            .onHover { hovered = $0 }.animation(.easeOut(duration: 0.06), value: hovered || focused)
    }
}

/// The pill keeps its open paint after the pointer moves into its native menu.
struct ReferenceMenuTrackingSurface: ViewModifier {
    @ViewState private var hovered = false
    @ViewState private var tracking: ObjectIdentifier?
    @Environment(\.isEnabled) private var enabled
    @Environment(\.plaudeReduceMotion) private var reduced
    func body(content: Content) -> some View {
        content.background(RoundedRectangle(cornerRadius: 6).fill(Theme.text.opacity(enabled ? tracking != nil ? hovered ? 0.15 : 0.1 : hovered ? 0.05 : 0 : 0)))
            .contentShape(RoundedRectangle(cornerRadius: 6)).onHover { hovered = $0 }
            .animation(reduced ? nil : .easeOut(duration: 0.06), value: hovered)
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didBeginTrackingNotification)) { note in
                if hovered, tracking == nil, let menu = note.object as? NSMenu { tracking = ObjectIdentifier(menu) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSMenu.didEndTrackingNotification)) { note in
                if let menu = note.object as? NSMenu, tracking == ObjectIdentifier(menu) { tracking = nil }
            }
            .onDisappear { tracking = nil }
    }
}

struct CodeContextFlow: Layout {
    var spacing: CGFloat = 6
    var rowSpacing: CGFloat = 6
    private func rows(_ subviews: Subviews, width: CGFloat) -> ([[Int]], [CGSize]) {
        let sizes = subviews.map { view -> CGSize in
            let ideal = view.sizeThatFits(.unspecified)
            return view.sizeThatFits(ProposedViewSize(width: min(width, ideal.width), height: nil))
        }
        var rows: [[Int]] = [[]], x: CGFloat = 0
        for index in sizes.indices {
            let next = sizes[index].width
            if x > 0 && x + spacing + next > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append(index); x += (x > 0 ? spacing : 0) + next
        }
        return (rows, sizes)
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = subviews.reduce(0) { $0 + $1.sizeThatFits(.unspecified).width } + CGFloat(max(0, subviews.count - 1)) * spacing
        // SwiftUI also probes Layout with zero/infinite proposals while deriving
        // a window's minimum and ideal size. Never propagate an infinite size.
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? ideal
        let (rows, sizes) = rows(subviews, width: max(1, width))
        let height = rows.reduce(0) { $0 + ($1.map { sizes[$0].height }.max() ?? 0) } + CGFloat(max(0, rows.count - 1)) * rowSpacing
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (rows, sizes) = rows(subviews, width: max(1, bounds.width))
        var y = bounds.minY
        for row in rows {
            let height = row.map { sizes[$0].height }.max() ?? 0
            var x = bounds.minX
            for index in row {
                subviews[index].place(at: CGPoint(x: x, y: y + (height - sizes[index].height) / 2), anchor: .topLeading, proposal: ProposedViewSize(sizes[index]))
                x += sizes[index].width + spacing
            }
            y += height + rowSpacing
        }
    }
}

/// Contained CDS segmented controls hover their ink, not the entire track.
struct SegmentedModeButtonStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View { Body(label: configuration.label, selected: selected) }
    private struct Body<Label: View>: View {
        let label: Label
        let selected: Bool
        @ViewState private var hovered = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.plaudeReduceMotion) private var reduced
        var body: some View {
            label.foregroundStyle(selected || hovered && enabled ? Theme.text : Theme.quiet)
                .contentShape(Rectangle()).environment(\.cdsIconHovered, hovered && enabled)
                .onHover { hovered = $0 }.animation(reduced ? nil : .easeOut(duration: 0.06), value: hovered)
        }
    }
}

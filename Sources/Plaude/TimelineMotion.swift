import SwiftUI

/// Installed renderer cc1aae219: FH/IH, zU and mW. Keep each interaction's own timing.
enum TimelineMotion {
    static let expand = Animation.timingCurve(0.19, 1, 0.22, 1, duration: 0.2)
    static let textExpand = Animation.easeOut(duration: 0.3)
    static let statusEnter = Animation.easeInOut(duration: 0.25)
    static let statusExit = Animation.easeInOut(duration: 0.15)
}

private struct ThoughtHeight: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct TimelineThoughtText: View {
    let text: String
    let streaming: Bool
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var expanded = false
    @ViewState private var hovered = false
    @ViewState private var height: CGFloat = 0
    private var clipped: Bool { !streaming && height > 200 }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(text).font(Theme.sans(14)).tracking(-0.15).lineSpacing(5.6).foregroundStyle(Theme.secondary)
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(GeometryReader { geometry in Color.clear.preference(key: ThoughtHeight.self, value: geometry.size.height) })
                .frame(height: clipped && !expanded ? 200 : height > 0 ? height : nil, alignment: .top)
                .clipped()
                .mask(alignment: .bottom) {
                    if clipped && !expanded {
                        VStack(spacing: 0) {
                            Rectangle()
                            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 40)
                        }
                    } else { Rectangle() }
                }
            if clipped {
                Button(expanded ? "显示更少" : "显示更多") { expanded.toggle() }
                    .font(Theme.sans(12)).foregroundStyle(Theme.quiet).buttonStyle(.plain)
                    .opacity(expanded || hovered ? 1 : 0)
                    .accessibilityLabel(expanded ? "收起思考内容" : "展开思考内容")
            }
        }.onPreferenceChange(ThoughtHeight.self) { height = $0 }
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : TimelineMotion.textExpand, value: expanded)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovered)
    }
}

/// Crossfade the actual status labels; do not animate the entire transcript on every token.
struct TimelineStatusText: View {
    let text: String
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    @ViewState private var previous: String?
    @ViewState private var visible = true
    @ViewState private var previousVisible = false
    var body: some View {
        ZStack(alignment: .leading) {
            if let previous { Text(previous).foregroundStyle(Theme.quiet).opacity(previousVisible ? 1 : 0).accessibilityHidden(true) }
            ThinkingShimmer(text: text).opacity(visible ? 1 : 0)
        }.onChange(of: text) { old, _ in
            guard !reduceMotion else { previous = nil; visible = true; return }
            previous = old; previousVisible = true; visible = false
            withAnimation(TimelineMotion.statusEnter) { visible = true }
            withAnimation(TimelineMotion.statusExit) { previousVisible = false }
        }.task(id: text) {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            previous = nil
        }
    }
}

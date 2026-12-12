import SwiftUI

struct ArtifactSplitView<Conversation: View, Panel: View>: View {
    let expanded: Bool
    var shown = true
    var minimumSplitWidth: CGFloat = 700
    var minimumPaneWidth: CGFloat = 340
    @ViewBuilder let conversation: () -> Conversation
    @ViewBuilder let panel: () -> Panel
    @AppStorage("artifactPanelFraction") private var fraction = 0.49
    @GestureState private var translation: CGFloat = 0
    @ViewState private var hovering = false
    var body: some View {
        GeometryReader { geometry in
            let total = geometry.size.width
            let minimum = min(minimumPaneWidth, total * 0.4)
            let panelWidth = min(total - minimum, max(minimum, total * fraction - translation))
            let full = shown && (total < minimumSplitWidth || expanded)
            let conversationWidth = shown && !full ? total - panelWidth - 1 : total
            HStack(spacing: 0) {
                // Keep the transcript mounted through panel changes so scroll,
                // tool expansion, text selection and question drafts survive.
                conversation().environment(\.plaudeContentWidth, conversationWidth).frame(width: conversationWidth)
                    .frame(width: full ? 0 : conversationWidth).clipped().opacity(full ? 0 : 1)
                    .allowsHitTesting(!full).accessibilityHidden(full)
                Rectangle().fill(hovering || translation != 0 ? Theme.clay.opacity(0.6) : Theme.border)
                    .frame(width: shown && !full ? 1 : 0).overlay { Color.clear.frame(width: 12).contentShape(Rectangle()) }
                    .allowsHitTesting(shown && !full)
                    .onHover { hovering = $0; if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1)
                        .updating($translation) { value, state, _ in state = value.translation.width }
                        .onEnded { value in fraction = min(0.72, max(0.28, fraction - value.translation.width / total)) })
                panel().environment(\.plaudeContentWidth, full ? total : panelWidth)
                    .frame(width: full ? total : panelWidth).frame(width: shown ? (full ? total : panelWidth) : 0)
                    .clipped().opacity(shown ? 1 : 0).allowsHitTesting(shown).accessibilityHidden(!shown)
            }
        }
    }
}

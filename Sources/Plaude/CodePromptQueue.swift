import SwiftUI

struct CodePromptQueue: View {
    @EnvironmentObject var store: AppStore
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("队列 · \(store.queuedPrompts.count)").font(Theme.sans(11)).foregroundStyle(Theme.quiet)
                Spacer()
                if !store.busy {
                    Button("继续发送") { store.resumeQueuedPrompts() }.buttonStyle(MotionButtonStyle()).font(Theme.sans(11)).disabled(!store.isConnected)
                }
            }
            ForEach(Array(store.queuedPrompts.enumerated()), id: \.element.id) { index, prompt in
                HStack(spacing: 7) {
                    Text("\(index + 1)").foregroundStyle(Theme.quiet).monospacedDigit()
                    Text(prompt.text.isEmpty ? "\(prompt.files.count) 个附件" : prompt.text).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    Button { store.editQueuedPrompt(prompt) } label: { CDSIcon(symbol: "Edit", size: 13) }
                        .buttonStyle(MotionButtonStyle()).disabled(!store.draft.isEmpty || !store.attachments.isEmpty || !store.composerQuotes.isEmpty).help("编辑排队消息")
                    Button { store.queuedPrompts.removeAll { $0.id == prompt.id } } label: { CDSIcon(symbol: "X", size: 13) }
                        .buttonStyle(MotionButtonStyle()).help("从队列中移除")
                }.font(Theme.sans(12)).padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Theme.hover.opacity(0.55), in: RoundedRectangle(cornerRadius: 8))
            }
        }.padding(.bottom, 3).accessibilityElement(children: .contain).accessibilityLabel("等待发送的消息")
    }
}

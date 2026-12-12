import SwiftUI

/// Presentation of the same AppStore-owned Pi question transaction. The
/// original question deck keeps its drafts, request IDs, multi-choice and ACKs.
struct ClawdCallQuestionPane: View {
    @ObservedObject var call: ClawdCallController
    var maximumHeight: CGFloat = 240
    var measured: ((CGFloat) -> Void)?
    @ViewState private var height: CGFloat = 150
    var body: some View {
        if let form = call.pendingQuestion, let session = call.session {
            ScrollView {
                SidebarWebSurface(role: "question", filter: String(Int(max(56, maximumHeight - 100))), permissionSession: session,
                    onHeight: { height = max(60, $0) })
                    .environmentObject(call.permissionStore)
                    .frame(height: height)
                    .id(session + ":" + form["itemID"].string)
            }.frame(height: min(maximumHeight, height))
                .scrollIndicators(height > maximumHeight ? .automatic : .hidden)
                .onChange(of: height, initial: true) { _, value in measured?(min(value, maximumHeight)) }
                .accessibilityIdentifier("clawd.call.question")
        }
    }
}

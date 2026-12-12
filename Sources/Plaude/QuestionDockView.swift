import SwiftUI

/// The interactive form belongs to the composer dock. The transcript contains
/// only confirmed answers, never a second live form or a fabricated empty one.
struct QuestionDockView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.plaudeWindowSize) private var windowSize
    @ViewState private var height: CGFloat = 260
    var body: some View {
        if let payload = store.activeQuestionPayload {
            SidebarWebSurface(role:"question",filter:String(Int(max(180,min(420,windowSize.height*0.44))))) { height = $0 }
                .frame(height:height)
                .id((store.sessionID ?? "")+":"+payload["itemID"].string)
                .accessibilityLabel(InterfaceLanguage.text("回答问题"))
        }
    }
}

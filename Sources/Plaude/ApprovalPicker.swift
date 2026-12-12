import SwiftUI
import PiKit

extension ApprovalMode {
    var title: String {
        switch self { case .smart: "自动"; case .manual: "请求批准"; case .off: "跳过审批" }
    }
    var detail: String {
        switch self {
        case .smart: "读取和搜索自动通过，其他工具先询问"
        case .manual: "每次调用工具前询问"
        case .off: "仅当前会话，工具执行前不再询问"
        }
    }
}

struct ApprovalPickerButton: View {
    @EnvironmentObject var store: AppStore
    @ViewState private var piWidth: CGFloat = 128
    var fontSize: CGFloat = 12
    private var width: CGFloat {
        if store.antigravityMode { return store.antigravityPermissionPreset == .requestReview ? 130 : 104 }
        if store.codexMode { return 118 }
        return piWidth
    }
    var body: some View {
        SidebarWebSurface(role: "approvalTrigger", onApprovalTriggerWidth: { if piWidth != $0 { piWidth = $0 } })
            .frame(width: width, height: store.antigravityMode || store.codexMode ? 28 : 26)
            .accessibilityLabel("选择权限模式")
    }
}


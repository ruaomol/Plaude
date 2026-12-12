import SwiftUI

struct ClawdCallPermission:Identifiable {
    let session:String
    let request:PermissionRequest
    var id:UUID { request.id }
}

/// The original ApprovalCard and ApprovalDecisions, projected from AppStore.
/// This surface owns only its measured size; the RPC and options never move.
struct ClawdCallPermissionPane:View {
    @ObservedObject var call:ClawdCallController
    var maximumHeight:CGFloat=112
    var measured:((CGFloat)->Void)?
    var collapse:(()->Void)?
    @ViewState private var cardHeight:CGFloat=34
    var body:some View {
        if let pending=call.pendingPermissions.first {
            VStack(spacing:0) {
                SidebarWebSurface(role:"permission",filter:pending.id.uuidString,permissionSession:pending.session,onHeight:{cardHeight=$0})
                    .environmentObject(call.permissionStore)
                    .frame(height:min(cardHeight,max(64,maximumHeight)))
                    .id(pending.id)
            }.accessibilityIdentifier("clawd.call.permission")
                .onChange(of:cardHeight,initial:true) { _,height in measured?(min(height,maximumHeight)+20.5) }
                .overlay(alignment:.topLeading) {
                        if let collapse {
                        Button(action:collapse) { CDSIcon(symbol:"CaretUp",size:12).frame(width:22,height:22) }
                            .buttonStyle(ReferenceButtonStyle(radius:7)).foregroundStyle(Theme.quiet)
                            .help(InterfaceLanguage.text("收起确认")).accessibilityLabel(InterfaceLanguage.text("收起确认"))
                            .accessibilityIdentifier("clawd.call.permission.collapse")
                            .padding(.top,6)
                        }
                }
        }
    }
}

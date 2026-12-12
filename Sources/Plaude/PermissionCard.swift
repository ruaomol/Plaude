import SwiftUI

struct PermissionCard:View {
    @EnvironmentObject private var store:AppStore
    @Environment(\.plaudeWindowSize) private var windowSize
    let request:PermissionRequest
    @ViewState private var height:CGFloat?
    var body:some View {
        SidebarWebSurface(role:"permission",filter:request.id.uuidString,onHeight:{height=$0})
            .frame(height:min(height ?? (store.mode == .bot ? 44:180),max(store.mode == .bot ? 44:180,min(440,windowSize.height*0.44)))).id(request.id).accessibilityLabel("权限请求")
    }
}

struct CodeProviderPermissionDock: View {
    @Environment(\.plaudeWindowSize) private var windowSize
    let provider: CodeProvider
    let session: String
    let requestID: String
    @ViewState private var height: CGFloat?

    var body: some View {
        SidebarWebSurface(role: provider.rawValue + "Permission", filter: requestID, permissionSession: session, onHeight: { height = $0 })
            .frame(height: min(height ?? 164, max(164, min(420, windowSize.height * 0.44))))
            .accessibilityLabel("权限请求")
    }
}

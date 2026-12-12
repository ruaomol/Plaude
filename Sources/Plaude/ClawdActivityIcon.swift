import SwiftUI
import PiKit

/// A restrained native outline, with the same thinking rhythm as the call.
struct ClawdActivityIcon:View {
    let kind:ClawdWorkKind
    var reduced=false
    var skin: ClawdProviderSkin = .plaude
    private var symbol:String {
        switch kind {
        case .read:return "File"
        case .search:return "Search"
        case .write:return "Edit"
        case .execute:return "CommandLine"
        case .delegate:return "Users"
        case .workspace:return "Folder"
        case .context:return "Scroll"
        case .done:return "Check"
        case .error:return "WarningCircle"
        default:return "Lightbulb"
        }
    }
    private var iconTint: Color {
        if kind == .error { return Theme.activity }
        return skin == .plaude ? Theme.secondary : skin.bubbleAccent
    }
    var body:some View {
        GeometryReader { geometry in
            CDSIcon(symbol:symbol,size:min(geometry.size.width,geometry.size.height)*0.8)
                .foregroundStyle(iconTint)
                .modifier(ClawdIconFeedback())
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityHidden(true)
    }
}

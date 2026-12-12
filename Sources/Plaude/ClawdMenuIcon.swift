import SwiftUI

enum ClawdMenuSymbol { case newChat,chat,window,settings,hide,check,call,history,tasks,music }

struct ClawdMenuIcon:View {
    let symbol:ClawdMenuSymbol
    var selected=false
    private var glyph:String {
        switch symbol {
        case .newChat:return "Create"
        case .chat:return "Chat"
        case .window:return "ArrowOutSquare"
        case .settings:return "Settings"
        case .hide:return "EyeSlash"
        case .check:return "Check"
        case .call:return "Phone"
        case .history:return "History"
        case .tasks:return "Checklist"
        case .music:return "PlayCircle"
        }
    }
    var body:some View {
        GeometryReader { geometry in
            CDSIcon(symbol:glyph,size:min(geometry.size.width,geometry.size.height))
                .foregroundStyle(selected ? Theme.text:Theme.secondary)
                .modifier(ClawdIconFeedback(rotation:symbol == .settings ? 12:0))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.accessibilityHidden(true)
    }
}

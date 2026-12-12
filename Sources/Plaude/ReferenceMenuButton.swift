import AppKit
import SwiftUI
import PiKit

enum ReferenceMenuSide: String { case top, bottom }

enum ReferenceMenuAvatar {
    case coworker(BotCoworker), group([BotCoworker])
    case callCharacter(image: String)
    var payload: [String: Any] {
        func figure(_ bot: BotCoworker) -> [String: String] {
            ["id": bot.id, "avatarShape": bot.avatarShape, "avatarColor": bot.avatarColor]
        }
        switch self {
        case .coworker(let bot): return ["kind": "coworker", "shape": bot.avatarShape, "color": bot.avatarColor]
        case .group(let members): return ["kind": "room", "members": members.map(figure)]
        case .callCharacter(let image): return ["kind": "call-character", "image": image]
        }
    }
}

/// Data and native anchors only. Claude's bundled Menu owns the popup,
/// keyboard navigation, selection marks, placement and enter/exit animation.
struct ReferenceMenuItem {
    let id: String
    var title: String = ""
    var description: String = ""
    var symbol: String = ""
    var checked: Bool? = nil
    var enabled = true
    var destructive = false
    var shortcut = ""
    var separator = false
    var heading = false
    var avatar: ReferenceMenuAvatar?
    var payload: [String: Any] {
        var value: [String: Any] = ["id":id,"title":title,"description":description,"symbol":symbol,"enabled":enabled,"destructive":destructive,"shortcut":shortcut,"separator":separator,"heading":heading]
        if let checked { value["checked"] = checked }
        if let avatar { value["avatar"] = avatar.payload }
        return value
    }
    static var divider: Self { .init(id:UUID().uuidString,separator:true) }
    static func section(_ id: String, title: String) -> Self { .init(id:id,title:title,enabled:false,heading:true) }
}

struct ReferenceMenuButton<Label: View>: View {
    enum Presentation { case mainWindow, sourceWindow }
    @EnvironmentObject private var store: AppStore
    @StateObject private var anchor = MenuAnchorState()
    let accessibilityLabel: String
    var items: [ReferenceMenuItem]
    var minimumWidth: CGFloat = 200
    var side: ReferenceMenuSide = .bottom
    var kind: ReferenceButtonStyle.Kind = .ghost
    /// Menu triggers use the same radius as the native control around them.
    /// Code and Bot settings opt into the softer card treatment.
    var radius: CGFloat = 6
    var presentation: Presentation = .mainWindow
    var onPresentationChange: ((Bool) -> Void)? = nil
    var onSelect: (String) -> Void
    @ViewBuilder var label: () -> Label
    private var opened: Bool { guard let menu=store.referenceMenu,let view=anchor.view else { return false };return menu.sourceView === view }
    var body: some View {
        Button {
            guard let view=anchor.view,let window=view.window else { return }
            let request=ReferenceMenuRequest(kind:"custom",screenAnchor:window.convertToScreen(view.convert(view.bounds,to:nil)),rowID:nil,sourceView:view,returnResponder:window.firstResponder)
            request.label=accessibilityLabel;request.items=items;request.minimumWidth=minimumWidth;request.onSelect=onSelect
            request.preferredSide = side
            request.externalPresentation = presentation == .sourceWindow
            let replacing = presentation == .sourceWindow && store.referenceMenu != nil
            store.referenceMenu=request
            if !replacing { store.nativeMenuDepth+=1 }
            if presentation == .sourceWindow {
                anchor.menu?.close()
                let dark = window.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                anchor.menu = ReferenceDetachedMenu(store: store, request: request, dark: dark,
                    reduced: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            }
        } label: { label() }
        .buttonStyle(ReferenceButtonStyle(kind: kind, expanded:opened, radius: radius))
        .background(MenuAnchor(state:anchor).allowsHitTesting(false))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.isButton)
        .onChange(of:opened) { _,value in onPresentationChange?(value) }
        .onDisappear { anchor.menu?.dismiss(); anchor.menu = nil }
    }
}

private final class MenuAnchorState: ObservableObject {
    weak var view:NSView?
    var menu: ReferenceDetachedMenu?
}
private final class MenuAnchorView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
private struct MenuAnchor: NSViewRepresentable {
    let state:MenuAnchorState
    func makeNSView(context:Context)->NSView { let view=MenuAnchorView();state.view=view;return view }
    func updateNSView(_ view:NSView,context:Context) { state.view=view }
}

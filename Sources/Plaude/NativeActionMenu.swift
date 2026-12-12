import SwiftUI

struct NativeMenuAction {
    let title:String
    let symbol:String
    var key=""
    var destructive=false
    var enabled=true
    let perform:()->Void
}

/// Compatibility for existing library actions; the popup is now the bundled
/// Claude Menu rather than NSMenu. Callbacks and disabled guards stay native.
struct NativeActionMenu:View {
    let label:String
    let actions:[NativeMenuAction?]
    @Binding var presented:Bool
    @Binding var focused:Bool
    @FocusState private var keyboardFocused:Bool
    private let symbols=["checkmark":"Check","pin":"Pin","pencil":"Edit","pencil.line":"Edit","archivebox":"Archive","trash":"Trash","folder":"Folder","folder.badge.plus":"FolderPlus","doc.on.doc":"Copy","arrow.up.forward.square":"ArrowOutSquare","arrow.clockwise":"ArrowClockwise","eye":"Eye","eye.slash":"EyeSlash","square.and.arrow.up":"Share","ellipsis":"DotsHorizontal"]
    private var items:[ReferenceMenuItem] {
        actions.enumerated().map { index,action in
            guard let action else { return .init(id:String(index),separator:true) }
            return .init(id:String(index),title:action.title,symbol:symbols[action.symbol] ?? "",enabled:action.enabled,destructive:action.destructive,shortcut:action.key)
        }
    }
    var body:some View {
        ReferenceMenuButton(accessibilityLabel:label,items:items,onPresentationChange:{presented=$0},onSelect:{ id in
            guard let index=Int(id),actions.indices.contains(index),let action=actions[index],action.enabled else { return };action.perform()
        }) { CDSIcon(symbol:"DotsVertical",size:18).frame(width:28,height:28) }
        .focused($keyboardFocused).onChange(of:keyboardFocused) { _,value in focused=value }
    }
}

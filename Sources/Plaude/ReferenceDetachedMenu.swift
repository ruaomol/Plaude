import AppKit
import SwiftUI
import Combine

private final class ReferenceMenuPanel:NSPanel {
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { false }
}

/// Native hosting only. Claude's original Menu supplies rows, focus, keyboard,
/// padding, placement, shadows and transitions in its own unclipped surface.
@MainActor final class ReferenceDetachedMenu:NSObject,NSWindowDelegate {
    private let store:AppStore
    private let request:ReferenceMenuRequest
    private var panel:NSPanel?
    private var subscription:AnyCancellable?
    private var local:Any?
    private var closed=false
    init(store:AppStore,request:ReferenceMenuRequest,dark:Bool,reduced:Bool) {
        self.store=store;self.request=request
        super.init()
        request.closePresentation = { [weak self] in self?.dismiss() }
        let hasCallPortraits=request.items.contains { if case .callCharacter? = $0.avatar { return true }; return false }
        let rowHeight:CGFloat=hasCallPortraits ? 68:36
        let height=min(360,CGFloat(request.items.count)*rowHeight+request.screenAnchor.height+40)
        let size=CGSize(width:max(164,request.minimumWidth+32),height:height)
        let screen=request.sourceView?.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame ?? .zero
        var frame=CGRect(x:request.screenAnchor.maxX-size.width+12,y:request.screenAnchor.maxY+12-size.height,width:size.width,height:size.height)
        if request.preferredSide == .top { frame.origin.y = request.screenAnchor.minY - 12 }
        frame.origin.x=min(max(frame.minX,screen.minX+4),screen.maxX-frame.width-4)
        frame.origin.y=min(max(frame.minY,screen.minY+4),screen.maxY-frame.height-4)
        let window=ReferenceMenuPanel(contentRect:frame,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.isOpaque=false;window.backgroundColor = .clear;window.hasShadow=false
        window.becomesKeyOnlyIfNeeded=false
        // A sheet is its own child window. Inherit­ing the source window's
        // normal level lets AppKit place this menu behind that sheet, which
        // makes the choices appear to belong to the document behind it. Use
        // the system popup level while retaining the parent relationship for
        // dismissal and screen movement.
        let sourceLevel = request.sourceView?.window?.level.rawValue ?? NSWindow.Level.normal.rawValue
        window.level = NSWindow.Level(rawValue: max(sourceLevel, NSWindow.Level.popUpMenu.rawValue))
        window.collectionBehavior=[.fullScreenAuxiliary,.moveToActiveSpace]
        window.identifier=NSUserInterfaceItemIdentifier("PlaudeReferencePermissionMenu")
        window.contentView=NSHostingView(rootView:SidebarWebSurface(role:"popup",filter:request.id.uuidString)
            .environmentObject(store).environment(\.colorScheme,dark ? .dark:.light).environment(\.plaudeReduceMotion,reduced)
            .frame(width:size.width,height:size.height))
        panel=window
        window.delegate=self
        request.sourceView?.window?.addChildWindow(window,ordered:.above)
        subscription=store.$referenceMenu.receive(on:RunLoop.main).sink { [weak self] current in
            guard let self,current?.id != self.request.id else { return };self.close()
        }
        local=NSEvent.addLocalMonitorForEvents(matching:[.leftMouseDown,.rightMouseDown]) { [weak self] event in
            if let self,event.window !== self.panel { self.dismiss() }
            return event
        }
        window.orderFrontRegardless()
        window.makeKey()
    }
    func dismiss() {
        if store.referenceMenu?.id == request.id {
            store.referenceMenu=nil;store.nativeMenuDepth=max(0,store.nativeMenuDepth-1)
        }
        close()
    }
    func close() {
        guard !closed else { return };closed=true
        request.closePresentation = nil
        subscription?.cancel();subscription=nil
        if let local { NSEvent.removeMonitor(local);self.local=nil }
        if let panel {
            // Nonactivating panels own keyboard focus while another app stays
            // active. Restore only from our actual key menu, never from a late
            // replacement or an outside click that already chose another key.
            let parent=panel.parent,restore=panel.isKeyWindow && (store.referenceMenu == nil || store.referenceMenu?.id == request.id)
            self.panel=nil;panel.delegate=nil;parent?.removeChildWindow(panel);panel.orderOut(nil);panel.close()
            if restore,let parent,parent.isVisible,!parent.ignoresMouseEvents {
                if let editor=request.returnResponder as? ComposerTextView {
                    if editor.window === parent,editor.isEditable,!editor.isHiddenOrHasHiddenAncestor,!editor.visibleRect.isEmpty {
                        if let owner=parent as? ClawdInputFocusOwner { owner.focusEditor(acquireKey:true) }
                        else { parent.makeKey();parent.makeFirstResponder(editor) }
                    }
                } else { parent.makeKey();parent.makeFirstResponder(request.returnResponder ?? request.sourceView) }
            }
        }
        request.didDismiss()
    }
    func windowWillClose(_ notification:Notification) { dismiss() }
}

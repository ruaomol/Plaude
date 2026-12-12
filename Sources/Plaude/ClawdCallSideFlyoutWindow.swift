import AppKit
import SwiftUI

private final class ClawdSideFlyoutPanel:NSPanel {
    var dismiss:(()->Void)?
    override var canBecomeKey:Bool { true }
    override var canBecomeMain:Bool { false }
    override func cancelOperation(_ sender:Any?) { dismiss?() }
    override func constrainFrameRect(_ frameRect:NSRect,to screen:NSScreen?)->NSRect { frameRect }
}

/// One owned child panel. The rail keeps its native frame and pointer target;
/// this independent spring carries the selected strip between actual controls.
/// A closing strip releases interaction immediately and can reverse in place.
@MainActor final class ClawdCallSideFlyoutWindow {
    let window:NSPanel
    private let call:ClawdCallController
    private let presentation:ClawdCallIslandPresentation
    private weak var parent:NSWindow?
    private var host:ClawdSurfaceHosting<ClawdCallSideFlyoutView>?
    private var tray:ClawdCallIslandPresentation.Tray?
    private var edge=ClawdCallIslandPlacement.Edge.left
    private var screen=CGRect.zero,anchor=CGPoint.zero,rail=CGRect.zero
    private var contentWidth:CGFloat=320,contentHeight:CGFloat=64
    private var heights:[ClawdCallIslandPresentation.Tray?:CGFloat]=[:]
    private var closing=false
    private var presented=false
    private var spring:ClawdCallIslandSpring?
    private var target:CGRect?
    private var timer:Timer?
    private var alphaFrom:CGFloat=0,alphaTarget:CGFloat=1,alphaBegan=0.0
    private var rootIdentity=""
    private var reduced:Bool { InterfaceMotion.reduced(mode:call.preferences.motion,system:NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) }
    init(call:ClawdCallController,presentation:ClawdCallIslandPresentation,parent:NSWindow) {
        self.call=call;self.presentation=presentation;self.parent=parent
        let panel=ClawdSideFlyoutPanel(contentRect:.zero,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.identifier=NSUserInterfaceItemIdentifier("PlaudeClawdSideFlyout")
        panel.title="Clawd";panel.isReleasedWhenClosed=false;panel.backgroundColor = .clear
        panel.isOpaque=false;panel.hasShadow=false;panel.isMovable=false;panel.isMovableByWindowBackground=false
        panel.hidesOnDeactivate=false;panel.becomesKeyOnlyIfNeeded=false
        panel.dismiss = { [weak presentation] in presentation?.dismiss() }
        window=panel
    }
    func show(tray:ClawdCallIslandPresentation.Tray?,edge:ClawdCallIslandPlacement.Edge,anchor:CGPoint,rail:CGRect,screen:CGRect,requestKey:Bool) {
        guard let parent,parent.isVisible else { hide(immediate:true);return }
        presented=true
        let opening = !window.isVisible,changed=self.tray != tray || self.edge != edge
        if changed { closeOwnedMenu() }
        self.tray=tray;self.edge=edge;self.anchor=anchor;self.rail=rail;self.screen=screen
        let desired:CGFloat=switch tray {
        case .sharing: call.showsActiveScreenShareControls ? 252:304
        case .music: 332
        case .tasks: 344
        case .approval: 356
        case .actions: 344
        case nil: presentation.caption == nil ? 108:244
        }
        contentWidth=min(desired,max(120,screen.width-rail.width-12))
        if changed || opening { contentHeight=heights[tray] ?? 64 }
        let reversing=closing;closing=false
        window.level=parent.level;window.appearance=parent.appearance;window.collectionBehavior=parent.collectionBehavior
        window.ignoresMouseEvents=tray == nil
        if tray == nil,window.isKeyWindow { window.resignKey();parent.makeKey() }
        updateRoot(interactive:true)
        if window.parent !== parent { window.parent?.removeChildWindow(window);parent.addChildWindow(window,ordered:.above) }
        if opening {
            window.setFrame(seed(),display:false);window.alphaValue=reduced ? 1:0
            window.orderFrontRegardless()
        }
        if opening || reversing { fade(to:1) }
        move(to:destination())
        if requestKey,tray != nil { window.makeKeyAndOrderFront(nil) }
    }
    func hide(immediate:Bool=false) {
        guard window.isVisible else { return }
        closeOwnedMenu()
        window.ignoresMouseEvents=true;updateRoot(interactive:false)
        presentation.setHovered(false,flyout:true)
        guard !immediate,!reduced else { finishHiding();return }
        guard !closing else { return }
        closing=true;fade(to:0);move(to:seed())
    }
    private func updateRoot(interactive:Bool) {
        let identity="\(String(describing:tray))-\(edge)-\(contentWidth)-\(screen.height)-\(interactive)-\(reduced)"
        guard rootIdentity != identity else { return };rootIdentity=identity
        let renderedTray=tray
        let root=ClawdCallSideFlyoutView(call:call,presentation:presentation,tray:renderedTray,width:contentWidth,maximumHeight:min(300,screen.height-16),interactive:interactive,reduced:reduced,measured:{ [weak self] height in
            self?.measured(height,tray:renderedTray)
        })
        if let host { host.rootView=root }
        else { let host=ClawdSurfaceHosting(rootView:root);host.sizingOptions=[];window.contentView=host;self.host=host }
    }
    private func measured(_ height:CGFloat,tray:ClawdCallIslandPresentation.Tray?) {
        guard presented,self.tray == tray,!closing,height.isFinite,height>0 else { return }
        let value=min(ceil(height),min(300,max(40,screen.height-16)));heights[tray]=value
        guard abs(contentHeight-value)>0.5 else { return }
        contentHeight=value;move(to:destination())
    }
    private func destination()->CGRect { ClawdCallSideIslandLayout.flyout(screen:screen,rail:rail,edge:edge,anchor:anchor,size:CGSize(width:contentWidth,height:contentHeight)) }
    private func seed()->CGRect { CGRect(x:anchor.x-18,y:anchor.y-18,width:36,height:36) }
    private func fade(to alpha:CGFloat) { alphaFrom=window.alphaValue;alphaTarget=alpha;alphaBegan=ProcessInfo.processInfo.systemUptime }
    private func move(to frame:CGRect) {
        let now=ProcessInfo.processInfo.systemUptime
        guard !reduced else { stop();window.setFrame(frame,display:true);window.alphaValue=alphaTarget;if closing { finishHiding() };return }
        if timer == nil,spring == nil,window.frame == frame,abs(window.alphaValue-alphaTarget)<0.001 { return }
        if target != frame {
            let mode:ClawdCallIslandSpring.Anchor=edge == .left ? .centerLeft:.centerRight
            let current=spring?.sample(at:now)
            spring=ClawdCallIslandSpring(frame:current?.frame ?? window.frame,target:frame,velocity:current?.velocity(for:mode) ?? .zero,at:now,anchor:mode)
            target=frame
        } else if let spring { window.setFrame(spring.sample(at:now).frame,display:true) }
        else { window.setFrame(frame,display:true) }
        guard timer == nil else { return }
        let timer=Timer(timeInterval:1/60,repeats:true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
        self.timer=timer;RunLoop.main.add(timer,forMode:.common)
    }
    private func tick() {
        let now=ProcessInfo.processInfo.systemUptime
        if let spring { window.setFrame(spring.sample(at:now).frame,display:true) }
        let fade=min(1,max(0,(now-alphaBegan)/(closing ? 0.14 : 0.20)))
        window.alphaValue=alphaFrom+(alphaTarget-alphaFrom)*(1-pow(1-fade,2))
        if fade>=1,spring?.settled(at:now) != false {
            if let target { window.setFrame(target,display:true) }
            stop();if closing { finishHiding() }
        }
    }
    private func finishHiding() {
        let restore=window.isKeyWindow
        stop();window.parent?.removeChildWindow(window);window.orderOut(nil)
        if restore,let parent,parent.isVisible,!parent.ignoresMouseEvents { parent.makeKey() }
        closing=false;presented=false;tray=nil;rootIdentity=""
    }
    private func stop() { timer?.invalidate();timer=nil;spring=nil;target=nil }
    private func owns(_ candidate:NSWindow?)->Bool {
        var current=candidate
        while let node=current { if node === window { return true };current=node.parent }
        return false
    }
    private func closeOwnedMenu() {
        if let request=call.permissionStore.referenceMenu,request.externalPresentation,
           owns(request.sourceView?.window) { request.closePresentation?() }
    }
    deinit { timer?.invalidate() }
}

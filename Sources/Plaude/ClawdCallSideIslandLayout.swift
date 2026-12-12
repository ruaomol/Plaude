import CoreGraphics

/// The rail never becomes a content panel. Each horizontal flyout is anchored
/// to its own control and grows inward, independently of the character window.
enum ClawdCallSideIslandLayout {
    static let railWidth:CGFloat=64
    static let compactHeight:CGFloat=80
    static let hoverHeight:CGFloat=280
    static func anchor(screen:CGRect,vertical:CGFloat)->CGFloat {
        let half = min(hoverHeight, availableHeight(screen))/2 + 8
        let proposed = (screen.minY + screen.height*vertical).rounded()
        return min(max(proposed, ceil(screen.minY + half)), floor(screen.maxY - half))
    }
    static func frame(screen:CGRect,edge:ClawdCallIslandPlacement.Edge,vertical:CGFloat,expanded:Bool,tray:ClawdCallIslandPresentation.Tray?)->CGRect {
        let height=min(expanded || tray != nil ? hoverHeight:compactHeight,availableHeight(screen))
        return CGRect(x:edge == .left ? ceil(screen.minX):floor(screen.maxX)-railWidth,
                      y:anchor(screen:screen,vertical:vertical)-height/2,width:railWidth,height:height)
    }
    private static func availableHeight(_ screen: CGRect) -> CGFloat {
        // The common center and both window origins must land on AppKit points.
        floor(max(0, floor(screen.maxY) - ceil(screen.minY) - 16) / 2) * 2
    }
    static func alignedSample(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX.rounded(), y: frame.minY.rounded(),
               width: frame.width.rounded(), height: frame.height.rounded())
    }
    static func offset(_ tray:ClawdCallIslandPresentation.Tray)->CGFloat {
        switch tray { case .sharing:114;case .tasks: -42;case .music: -78;case .actions,.approval:0 }
    }
    static func flyout(screen:CGRect,rail:CGRect,edge:ClawdCallIslandPlacement.Edge,anchor:CGPoint,size:CGSize)->CGRect {
        let width=min(size.width,max(120,screen.width-rail.width-12))
        let height=min(size.height,max(40,screen.height-16))
        return CGRect(x:edge == .left ? rail.maxX:rail.minX-width,
                      y:min(max(anchor.y-height/2,screen.minY+8),screen.maxY-height-8),width:width,height:height)
    }
}

enum ClawdCallPanelLayout { case standard, strip }

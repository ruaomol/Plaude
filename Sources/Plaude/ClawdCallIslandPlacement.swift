import AppKit

/// Stable display IDs survive NSScreen object replacement, rotation and Space
/// changes. Capture bounds use Quartz coordinates; panel bounds use AppKit.
struct ClawdCallIslandScreen: Equatable {
    let id: Int
    let frame: CGRect
    let visibleFrame: CGRect
    let captureFrame: CGRect
    static var current: [Self] {
        NSScreen.screens.compactMap { screen in
            guard let number=screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return Self(id:number.intValue,frame:screen.frame,visibleFrame:screen.visibleFrame,captureFrame:CGDisplayBounds(number.uint32Value))
        }
    }
}

struct ClawdCallIslandPlacement {
    enum Edge: String { case top, left, right }
    private(set) var edge = Edge.top
    private(set) var vertical: CGFloat = 0.5
    private(set) var screenID: Int?
    private(set) var horizontal: CGFloat = 0.5
    private var source: ClawdScreenShare.Source?
    private var lastCenter: CGPoint?

    /// An ordinary voice call starts as a small vertical status surface. Once
    /// positioned, returning from the full call keeps the user's chosen dock.
    mutating func selectVoice(screens: [ClawdCallIslandScreen], fallback: CGPoint) {
        source=nil;edge = .right;vertical=0.5;horizontal=1
        screenID=Self.nearest(to:fallback,in:screens)?.id;lastCenter=nil
    }

    mutating func select(_ source: ClawdScreenShare.Source?, screens: [ClawdCallIslandScreen], fallback: CGPoint) {
        self.source=source;horizontal=0.5;vertical=0.5;edge = .top
        screenID=preferred(in:screens)?.id ?? Self.nearest(to:fallback,in:screens)?.id
        lastCenter=nil
    }
    /// Keep the user's dock and relative anchor when metadata for the same
    /// selected surface changes; retain current bounds for display fallback.
    mutating func updateSource(_ source:ClawdScreenShare.Source) { self.source=source }
    mutating func resolve(in screens: [ClawdCallIslandScreen], fallback: CGPoint) -> ClawdCallIslandScreen? {
        guard let screen=screens.first(where: { $0.id == screenID }) ?? preferred(in:screens) ?? Self.nearest(to:lastCenter ?? fallback,in:screens) else { return nil }
        screenID=screen.id
        lastCenter=CGPoint(x:screen.visibleFrame.minX+screen.visibleFrame.width*horizontal,y:screen.visibleFrame.minY+screen.visibleFrame.height*vertical)
        return screen
    }
    mutating func drop(at point: CGPoint, centerX: CGFloat, screens: [ClawdCallIslandScreen]) {
        guard let screen=Self.nearest(to:point,in:screens) else { return }
        screenID=screen.id
        let left=abs(point.x-screen.visibleFrame.minX),right=abs(point.x-screen.visibleFrame.maxX)
        // Only an explicit edge drop changes orientation. A free drop retains
        // the original top-dock interaction, including across displays.
        let threshold=min(80,screen.visibleFrame.width*0.12)
        edge=min(left,right)<threshold ? (left<right ? .left:.right):.top
        vertical=min(1,max(0,(point.y-screen.visibleFrame.minY)/max(1,screen.visibleFrame.height)))
        horizontal=min(1,max(0,(centerX-screen.visibleFrame.minX)/max(1,screen.visibleFrame.width)))
        lastCenter=CGPoint(x:centerX,y:screen.visibleFrame.maxY)
    }
    /// Top and side docks have separate geometry. Side hover extends a vertical
    /// rail; each explicit control opens its own horizontal flyout inward.
    func frame(screen: CGRect, expanded: Bool, tray: ClawdCallIslandPresentation.Tray?, measuredHeight: CGFloat?, caption: Bool, permission: Bool,captionHeight:CGFloat?=nil,compactSharing:Bool=false) -> CGRect {
        guard edge != .top else {
            return ClawdCallIslandLayout.frame(screen:screen,expanded:expanded,tray:tray,measuredHeight:measuredHeight,horizontal:horizontal,caption:caption,permission:permission,captionHeight:captionHeight,compactSharing:compactSharing)
        }
        return ClawdCallSideIslandLayout.frame(screen:screen,edge:edge,vertical:vertical,expanded:expanded,tray:tray)
    }
    private func preferred(in screens: [ClawdCallIslandScreen]) -> ClawdCallIslandScreen? {
        guard let source else { return nil }
        if source.displayID != 0,let exact=screens.first(where: { $0.id == source.displayID }) { return exact }
        guard let bounds=source.captureBounds,!bounds.isEmpty,!bounds.isNull else { return nil }
        return screens.filter { $0.captureFrame.intersection(bounds).isEmpty == false }
            .max { Self.area($0.captureFrame.intersection(bounds)) < Self.area($1.captureFrame.intersection(bounds)) }
    }
    static func nearest(to point: CGPoint, in screens: [ClawdCallIslandScreen]) -> ClawdCallIslandScreen? {
        screens.min { distance(point,to:$0.frame) < distance(point,to:$1.frame) }
    }
    private static func distance(_ p: CGPoint, to r: CGRect) -> CGFloat {
        let x=max(r.minX-p.x,0,p.x-r.maxX),y=max(r.minY-p.y,0,p.y-r.maxY)
        return x*x+y*y
    }
    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0:rect.width*rect.height }
}

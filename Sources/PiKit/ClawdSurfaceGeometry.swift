import Foundation

/// Every companion surface is measured against the torso. Interactive
/// questions may expand this same surface; the original composer stays compact.
public struct ClawdSurfaceMetrics: Equatable {
    public let scale: CGFloat
    public var width: CGFloat { (152 * scale).rounded() }
    public var font: CGFloat { 12 * scale }
    public var smallFont: CGFloat { 10 * scale }
    public var padding: CGFloat { 9 * scale }
    public var lineHeight: CGFloat { 16 * scale }
    public var rowHeight: CGFloat { 24 * scale }
    public var composerMaxHeight:CGFloat { (184*scale).rounded() }
    public var thinkingSize:CGSize { CGSize(width:thoughtSize.width,height:max(thoughtSize.height,ceil(32*scale+18))) }
    public var maxHeight: CGFloat { (160 * scale).rounded() }
    public var textWidth: CGFloat { width - padding * 2 - 6 }
    public var tailHeight: CGFloat { 10 }
    public var thoughtSize: CGSize { CGSize(width:(56*scale).rounded(),height:(50*scale).rounded()) }
    public init(bodyWidth: CGFloat = 40) {
        scale = min(1.75, max(0.85, bodyWidth.isFinite ? bodyWidth / 40 : 1))
    }
}

public struct ClawdSurfacePlacement: Equatable {
    public let frame: CGRect
    public let tailX: CGFloat
    public let tailOnTop: Bool
    public var tip: CGPoint { CGPoint(x: frame.minX + tailX, y: tailOnTop ? frame.maxY - 4 : frame.minY + 4) }
    public static func availableHeight(to body:CGRect,in screen:CGRect,tailOnTop:Bool)->CGFloat {
        let safe=screen.insetBy(dx:7,dy:7)
        return min(safe.height,max(32,(tailOnTop ? body.minY-safe.minY:safe.maxY-body.maxY)+2))
    }
    public static func attached(to body: CGRect, size: CGSize, in screen: CGRect, preferredTailOnTop:Bool?=nil) -> Self {
        let safe = screen.insetBy(dx: 7, dy: 7)
        let width = min(size.width, safe.width)
        let above = safe.maxY - body.maxY, below = body.minY - safe.minY
        let onTop:Bool
        if let preferred=preferredTailOnTop {
            let current=preferred ? below:above,other=preferred ? above:below
            onTop=current>=size.height-2 || other<=current+20 ? preferred:!preferred
        } else { onTop=above < size.height - 2 && below > above }
        let height = min(size.height,availableHeight(to:body,in:screen,tailOnTop:onTop))
        let x = min(max(body.midX - width/2, safe.minX), safe.maxX - width).rounded()
        let y = min(max(onTop ? body.minY-height+2 : body.maxY-2, safe.minY), safe.maxY-height).rounded()
        // The tail always points at the visible part of an edge-peeking pet.
        let tail = min(width-19, max(19, body.midX-x))
        return .init(frame: CGRect(x: x, y: y, width: width, height: height), tailX: tail, tailOnTop: onTop)
    }
}


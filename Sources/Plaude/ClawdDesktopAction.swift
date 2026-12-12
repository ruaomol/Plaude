import AppKit
import PiKit

/// Projection only: the executor owns coordinates, permissions and delivery.
struct ClawdDesktopAction {
    let session: String
    let lifetime: String
    let revision: Int
    let point: CGPoint
    let screen: ClawdCallIslandScreen

    init?(_ event: JSON, screens: [ClawdCallIslandScreen], now: Double = Date.now.timeIntervalSince1970) {
        let pointer=event["pointer"]
        guard pointer["space"].string == "quartz-points",
              ["click","drag","scroll","type","set_value"].contains(pointer["action"].string),
              case .number(let x)=pointer["x"],case .number(let y)=pointer["y"],
              case .number(let at)=pointer["at"],x.isFinite,y.isFinite,at.isFinite,now-at >= -0.5,now-at<2,
              let revision=event["inputRevision"].integer,
              !event["sessionID"].string.isEmpty,!event["lifetime"].string.isEmpty,
              let screen=screens.first(where:{$0.captureFrame.contains(CGPoint(x:x,y:y))}) else { return nil }
        session=event["sessionID"].string;lifetime=event["lifetime"].string;self.revision=revision;self.screen=screen
        // Quartz global points -> the corresponding AppKit display; never use
        // NSScreen.main (which changes when the active display changes).
        point=CGPoint(x:screen.frame.minX+(x-screen.captureFrame.minX),y:screen.frame.maxY-(y-screen.captureFrame.minY))
    }
    func destination(body: CGRect, window: CGRect) -> CGPoint {
        let bounds=screen.visibleFrame
        let offset=CGPoint(x:body.midX-window.minX,y:body.midY-window.minY)
        let gap=max(22,body.width*0.65)
        // Stand beside the actual control; leave its centre unobscured. Pick
        // the side with room, and clamp the actual body rather than padding.
        let right=point.x+gap+body.width/2
        let center=CGPoint(x:right+body.width/2<bounds.maxX-8 ? right:point.x-gap-body.width/2,y:point.y)
        return CGPoint(x:min(max(center.x,bounds.minX+body.width/2+8),bounds.maxX-body.width/2-8)-offset.x,
                       y:min(max(center.y,bounds.minY+body.height/2+8),bounds.maxY-body.height/2-8)-offset.y)
    }
}

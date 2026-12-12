import Foundation
import CoreGraphics
@testable import Plaude

/// Pure production layout/spring checks. No NSApplication, visible window,
/// microphone, screen capture or model request is created.
@main struct IslandWingRevealChecks {
    @MainActor static func main() throws {
        var samples:[[String:Any]]=[]
        for width in [CGFloat(1440),320,280,140] {
            let screen=CGRect(x:-80,y:0,width:width,height:900)
            for caption in [false,true] {
                for permission in [false,true] {
                    let start=ClawdCallIslandLayout.frame(screen:screen,expanded:false,tray:nil,caption:caption,permission:permission)
                    let end=ClawdCallIslandLayout.frame(screen:screen,expanded:true,tray:nil,caption:caption,permission:permission)
                    let requested=caption ? ClawdCallIslandLayout.captionWidth:permission ? ClawdCallIslandLayout.permissionWidth:ClawdCallIslandLayout.collapsedWidth
                    let finalWidth=ClawdCallIslandLayout.expandedWidth(screenWidth:screen.width)
                    precondition(end.width == finalWidth)
                    let presentation=ClawdCallIslandPresentation()
                    presentation.setEdge(.top,topExpandedWidth:finalWidth)
                    func reveal(_ actual:CGFloat,_ reduced:Bool=false)->Double {
                        ClawdCallIslandLayout.wingReveal(outerWidth:actual,collapsedWidth:requested,
                            expandedWidth:presentation.topExpandedWidth,reduced:reduced)
                    }
                    // Previously a 320pt screen ended with reveal 0.7234,
                    // leaving 0.55pt blur and reduced opacity permanently.
                    precondition(reveal(end.width) == 1,"Settled icons retained a partial reveal at screen width \(width)")
                    let middle=(start.width+end.width)/2
                    if start.width<end.width {
                        precondition(reveal(start.width) == 0)
                        precondition(abs(reveal(middle)-0.5)<0.000001,"Intermediate native width lost its continuous reveal")
                        let spring=ClawdCallIslandSpring(frame:start,target:end,at:0)
                        let moving=reveal(spring.sample(at:0.04).frame.width)
                        precondition(moving>0 && moving<1,"Spring intermediate frame was snapped to a reveal endpoint")
                        precondition(reveal(end.width+8) == 1 && reveal(start.width-8) == 0,"Spring overshoot escaped the reveal bounds")
                    } else {
                        precondition(reveal(start.width) == 1,"A fully constrained bar cannot expand but must still show crisp controls")
                    }
                    precondition([start.width,middle,end.width].allSatisfy{reveal($0,true)==1},"Reduced motion retained a blurred reveal phase")
                    let standardEdge=ClawdCallIslandLayout.frame(screen:screen,expanded:true,tray:.sharing,horizontal:0.98,caption:caption,permission:permission)
                    let sharingEdge=ClawdCallIslandLayout.frame(screen:screen,expanded:true,tray:.sharing,horizontal:0.98,caption:caption,permission:permission,compactSharing:!permission)
                    let sharingWidth=ClawdCallIslandLayout.expandedWidth(screenWidth:width,compactSharing:!permission)
                    precondition(sharingEdge.width == sharingWidth && sharingEdge.midX == standardEdge.midX,"Compact sharing lost the dock anchor")
                    precondition(ClawdCallIslandLayout.wingReveal(outerWidth:sharingEdge.width,collapsedWidth:requested,expandedWidth:sharingWidth,reduced:false) == 1,
                                 "Compact sharing never completely revealed the call controls")
                    samples.append(["screenWidth":width,"caption":caption,"permission":permission,
                        "collapsedWidth":start.width,"expandedWidth":end.width,"settledReveal":reveal(end.width),
                        "sharingWidth":sharingWidth,"sharingCenter":sharingEdge.midX,
                        "midReveal":reveal(middle),"reducedReveal":reveal(start.width,true)])
                }
            }
        }
        let folder=URL(fileURLWithPath:"Artifacts/shared-screen-rootcause-20261118")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let result:[String:Any]=["passed":true,"pureLayoutOnly":true,"normalAndConstrainedScreens":true,"springIntermediate":true,"reducedMotion":true,"samples":samples]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("island-wing-reveal.json"))
        print("PASS: normal/constrained island wings settle sharply; continuous spring/reduced-motion reveal preserved")
    }
}

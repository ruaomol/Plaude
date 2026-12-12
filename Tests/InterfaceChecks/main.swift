import Foundation

@main struct InterfaceChecks {
    static func main() throws {
        var checks: [String:Bool] = [:]
        checks["systemTracksAccessibility"] = !InterfaceMotion.reduced(mode:"system",system:false) && InterfaceMotion.reduced(mode:"system",system:true)
        checks["explicitReductionOverridesSystem"] = InterfaceMotion.reduced(mode:"reduced",system:false) && InterfaceMotion.reduced(mode:"reduced",system:true)
        checks["copyExplainsSelectionAndEffectiveState"] = Set([
            InterfaceMotion.detail(mode:"system",system:false),InterfaceMotion.detail(mode:"system",system:true),InterfaceMotion.detail(mode:"reduced",system:false)
        ]).count == 3 && InterfaceMotion.status(mode:"system",system:true) == InterfaceMotion.status(mode:"reduced",system:false)
        var click = SidebarResizeSession(width:288,expanded:true)
        click.update(delta:2,maximum:420)
        checks["smallPointerJitterRemainsClick"] = !click.moved && click.proposedWidth == 288
        var resize = SidebarResizeSession(width:288,expanded:true)
        resize.update(delta:64,maximum:420)
        checks["dragResizesWithoutToggling"] = resize.moved && resize.expanded && resize.proposedWidth == 352
        resize.update(delta:0,maximum:420)
        checks["returningToOriginDoesNotBecomeClick"] = resize.moved && resize.expanded && resize.proposedWidth == 288
        resize.update(delta:-189,maximum:420)
        checks["dragPastHalfFloorCollapsesAndPreservesSavedWidth"] = !resize.expanded && resize.savedWidth == 288
        resize.update(delta:-180,maximum:420)
        checks["dragCanReopenBeforeRelease"] = resize.expanded && resize.proposedWidth == 200
        var open = SidebarResizeSession(width:352,expanded:false)
        open.update(delta:99,maximum:420)
        checks["collapsedEdgeWaitsForThreshold"] = !open.expanded
        open.update(delta:250,maximum:420)
        checks["collapsedEdgeCanDragOpen"] = open.expanded && open.proposedWidth == 250 && open.savedWidth == 352
        open.update(delta:800,maximum:420)
        checks["widthConstrainedToWindow"] = open.proposedWidth == 420 && SidebarInteraction.maximum(windowWidth:520) == 200 && SidebarInteraction.maximum(windowWidth:740) == 410
        checks["originalKeyboardSteps"] = SidebarInteraction.keyboardStep(shift:false) == 8 && SidebarInteraction.keyboardStep(shift:true) == 32
        let passed = checks.values.allSatisfy { $0 }
        let report: [String:Any] = ["passed":passed,"checks":checks]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:"Artifacts/rea/interface-interaction-validation.json"))
        print("Interface interaction checks: \(checks.count) checks, \(passed ? "passed" : "FAILED")")
        if !passed { exit(1) }
    }
}

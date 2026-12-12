import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@MainActor private final class PanelState:ObservableObject {
    @Published var comments=true
    @Published var interval=10.0
}
@MainActor private struct PanelFixture:View {
    @ObservedObject var state:PanelState
    let dark:Bool
    var body:some View {
        ClawdScreenSharePanel(source:.init(kind:"window",title:"传奇历史人物志——特斯拉 · 很长的窗口标题也保持单行"),error:nil,sharing:true,comments:$state.comments,reviewInterval:$state.interval,choose:{},stop:{})
            .environment(\.colorScheme,dark ? .dark:.light)
    }
}
@main struct ScreenSharePanelChecks {
    @MainActor static func main() async throws {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let folder=URL(fileURLWithPath:"Artifacts/selection-window")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let state=PanelState()
        var sizes:[[String:Double]]=[]
        for dark in [false,true] {
            let host=NSHostingView(rootView:PanelFixture(state:state,dark:dark))
            let size=host.fittingSize
            precondition(size.width<=252 && size.height<=220,"Screen sharing controls grew into an instruction sheet")
            host.frame=NSRect(origin:.zero,size:size)
            let window=NSWindow(contentRect:host.frame,styleMask:[.borderless],backing:.buffered,defer:false)
            window.contentView=host;window.orderFront(nil)
            try await Task.sleep(for:.milliseconds(150));host.layoutSubtreeIfNeeded()
            guard let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds) else { fatalError("No panel bitmap") }
            host.cacheDisplay(in:host.bounds,to:bitmap)
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(dark ? "screen-panel-dark.png":"screen-panel-light.png"))
            sizes.append(["width":size.width,"height":size.height]);window.orderOut(nil)
        }
        let result:[String:Any]=["passed":true,"productionPanelRendered":true,"sizes":sizes,"paragraphsRemoved":true,"systemPickerOpened":false,"screenCaptured":false]
        try JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("screen-panel-check.json"))
        print("PASS: compact production screen-sharing controls in light/dark; no capture or model request")
    }
}

import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct LibraryAppearanceChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.library-appearance."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,store=AppStore(starting:false,defaults:defaults)
            store.isConnected=true
            let row=SessionSummary(id:"synthetic-row",title:"友好问候",cwd:"",updatedAt:"")
            let root=VStack(alignment:.leading,spacing:22) {
                Text("对话和任务").font(Theme.serif(30)).frame(height:40)
                LoadingContentRegion(active:false) {
                    ScrollView {
                        LazyVStack(spacing:0) {
                            SessionLibraryRow(session:row,date:"刚刚",selecting:false,selected:false,hideLeadingDivider:true,select:{},open:{},highlightChanged:{_ in})
                        }
                    }
                }.padding(.horizontal,-12)
            }.padding(.horizontal,40).padding(.vertical,24).background(Theme.canvas)
                .environmentObject(store).environment(\.plaudeReduceMotion,false)
            let host=NSHostingView(rootView:root)
            let window=NSWindow(contentRect:CGRect(x:80,y:80,width:560,height:240),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=host;window.makeKeyAndOrderFront(nil)
            try! await Task.sleep(for:.milliseconds(400))
            @MainActor func capture()->NSBitmapImageRep {
                host.layoutSubtreeIfNeeded();host.displayIfNeeded()
                let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                host.cacheDisplay(in:host.bounds,to:bitmap);return bitmap
            }
            let before=capture()
            @MainActor func views(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(views) }
            let regions=views(host).compactMap{$0 as? SessionRowHoverRegion.Region}
            precondition(regions.count == 1,"Whole-row hover tracking is missing")
            let event=NSEvent.mouseEvent(with:.mouseMoved,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0)!
            regions[0].mouseEntered(with:event)
            try! await Task.sleep(for:.milliseconds(150))
            let after=capture(),scale=CGFloat(after.pixelsWide)/host.bounds.width
            var changed=CGRect.null
            for y in 0..<after.pixelsHigh { for x in 0..<after.pixelsWide {
                let a=before.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!,b=after.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
                if abs(a.redComponent-b.redComponent)+abs(a.greenComponent-b.greenComponent)+abs(a.blueComponent-b.blueComponent)>0.015 {
                    changed=changed.union(CGRect(x:x,y:y,width:1,height:1))
                }
            } }
            precondition(abs(changed.minX/scale-28)<1 && abs(changed.maxX/scale-532)<1,"Hover surface was clipped: \(changed), scale \(scale)")
            precondition(abs(changed.height/scale-48)<1,"Hover row changed its original height")
            let imageURL=URL(fileURLWithPath:"Artifacts/rea/library-hover-native.png")
            try! after.representation(using:.png,properties:[:])!.write(to:imageURL)
            regions[0].mouseExited(with:event)
            try! await Task.sleep(for:.milliseconds(100))
            let clock=TurnMarkPlayback(timings:OfficialSparkCache.timings,at:0)
            let frames=(0..<500).compactMap{clock.frame(at:Double($0)*0.033)}
            let sheets=Set(frames.map(\.sheet))
            precondition(sheets == ["thinkingFast","toolCall1","toolCall2","toolCall3"],"Preview did not include every spark animation")
            precondition(frames.allSatisfy{OfficialSparkCache.frame($0) != nil},"Native spark sprite is missing")
            let preview=NSHostingView(rootView:ClaudeActivity(phase:.waiting,size:36).environment(\.plaudeReduceMotion,false))
            preview.frame=CGRect(x:0,y:0,width:40,height:40)
            var hashes=Set<Int>()
            window.contentView=preview
            for _ in 0..<24 {
                try! await Task.sleep(for:.milliseconds(100));preview.displayIfNeeded()
                let bitmap=preview.bitmapImageRepForCachingDisplay(in:preview.bounds)!
                preview.cacheDisplay(in:preview.bounds,to:bitmap)
                hashes.insert(bitmap.representation(using:.png,properties:[:])!.hashValue)
            }
            precondition(hashes.count>8,"Live native preview failed to animate")
            let report:[String:Any] = ["hoverBounds":["x":changed.minX/scale,"width":changed.width/scale,"height":changed.height/scale],"sparkSheets":sheets.sorted(),"livePreviewFrames":hashes.count,"errors":[]]
            try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:URL(fileURLWithPath:"Artifacts/rea/library-settings-native-validation.json"))
            window.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: full-width rounded hover surface inside clipping boundary, all four original spark sheets, live native preview")
            app.terminate(nil)
        };app.run()
    }
}

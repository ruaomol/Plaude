import AppKit
import SwiftUI
import Vision
import PiKit
@testable import Plaude

@main struct LibraryRefreshChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.library-refresh."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let row:JSON = .object(["id":.string("stable-history"),"title":.string("Stable history fixture"),"source":.string("local"),"message_count":.number(2),"last_active":.number(1_792_000_000)])
            let response:JSON = .object(["sessions":.array([row]),"nextOffset":.null])
            var calls=0,waiting:CheckedContinuation<JSON,Error>?
            let transport=SessionLibraryTransport(delete:{_ in},exists:{_ in true},list:{fields in
                if fields["scope"] == nil { return response }
                calls += 1
                if calls>1 { return try await withCheckedThrowingContinuation { waiting=$0 } }
                return response
            })
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),sessionLibraryTransport:transport)
            store.isConnected=true
            let host=NSHostingView(rootView:SessionLibraryView().environmentObject(store).environment(\.plaudeContentWidth,560).environment(\.plaudeReduceMotion,false).background(Theme.canvas))
            let window=NSWindow(contentRect:CGRect(x:50,y:50,width:560,height:360),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=host;window.makeKeyAndOrderFront(nil)
            @MainActor func capture()->NSBitmapImageRep {
                host.layoutSubtreeIfNeeded();host.displayIfNeeded();let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
                host.cacheDisplay(in:host.bounds,to:bitmap);return bitmap
            }
            for _ in 0..<50 {if calls>0{break};try! await Task.sleep(for:.milliseconds(20))}
            try! await Task.sleep(for:.milliseconds(700))
            let before=capture(),request=VNRecognizeTextRequest();request.recognitionLevel = .accurate
            try! VNImageRequestHandler(cgImage:before.cgImage!).perform([request])
            let text=(request.results ?? []).compactMap{$0.topCandidates(1).first?.string}.joined(separator:" ")
            precondition(text.contains("Stable history fixture"),"Initial library fixture never appeared: \(text)")
            await store.refreshSessions()
            while waiting==nil {await Task.yield()}
            try! await Task.sleep(for:.milliseconds(500))
            let during=capture(),scale=CGFloat(before.pixelsWide)/host.bounds.width
            var changed=0,total=0
            for y in Int(86*scale)..<Int(134*scale) {for x in Int(30*scale)..<Int(530*scale) {
                let a=before.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!,b=during.colorAt(x:x,y:y)!.usingColorSpace(.deviceRGB)!
                if abs(a.redComponent-b.redComponent)+abs(a.greenComponent-b.greenComponent)+abs(a.blueComponent-b.blueComponent)>0.02 {changed += 1}
                total += 1
            }}
            precondition(Double(changed)/Double(total)<0.005,"A background refresh hid or moved existing history rows")
            try! during.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/library-refresh-retained-native.png"))
            waiting?.resume(returning:response);waiting=nil
            try! await Task.sleep(for:.milliseconds(150))
            window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: existing native history rows remain visible and stationary while the next catalog request is delayed; changed row pixels \(changed)/\(total)")
            app.terminate(nil)
        };app.run()
    }
}

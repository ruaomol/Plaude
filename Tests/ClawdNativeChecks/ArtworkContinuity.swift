import AppKit
import WebKit
import PiKit
@testable import Plaude

/// Real WebKit SVG frames, backing-layer bounds and renderer failure recovery.
/// Uses bundled resources only; does not start the backend or change settings.
@main struct ArtworkContinuityChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let folder=URL(fileURLWithPath:"Artifacts/artwork-continuity")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let pet=ClawdDesktopHitView(frame:CGRect(x:0,y:0,width:120,height:120)),art=pet.artwork
            let panel=NSPanel(contentRect:pet.bounds,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
            panel.contentView=pet;panel.backgroundColor = .clear;panel.isOpaque=false;panel.orderFrontRegardless()
            var ready:[String]=[],failures:[String]=[],records:[[String:Any]]=[]
            art.onReady={ ready.append($0) };art.onFailure={ failures.append($0) }
            @MainActor func wait(_ seconds:Double=0.04) async { try! await Task.sleep(for:.seconds(seconds)) }
            @MainActor func load(_ asset:String) async -> WKWebView {
                art.display(asset,reduced:false)
                for _ in 0..<125 { if art.displayedAsset == asset { break };await wait() }
                precondition(art.displayedAsset == asset,"Bundled SVG never became ready: \(asset)")
                await wait(0.32)
                return art.subviews.compactMap { $0 as? WKWebView }.first { $0.identifier?.rawValue == asset }!
            }
            @MainActor func sample(_ web:WKWebView,_ asset:String,_ time:Double,_ name:String?=nil) async {
                _ = try! await web.evaluateJavaScript("document.getAnimations().forEach(a=>{a.pause();a.currentTime=\(time*1000)});document.querySelector('svg').pauseAnimations();document.querySelector('svg').setCurrentTime(\(time));0")
                await wait()
                let image=try! await web.takeSnapshot(configuration:nil)
                let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
                var orange=0
                for y in stride(from:0,to:bitmap.pixelsHigh,by:2) { for x in stride(from:0,to:bitmap.pixelsWide,by:2) {
                    if let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB),c.alphaComponent>0.3,c.redComponent>0.55,c.redComponent>c.greenComponent*1.15,c.greenComponent>c.blueComponent*1.05 { orange+=1 }
                } }
                precondition(orange>10,"Character vanished from SVG: \(asset) at \(time)")
                let frame=art.layer!.frame
                precondition(abs(frame.minX)<0.5 && abs(frame.minY)<0.5 && abs(frame.width-pet.bounds.width)<0.5 && abs(frame.height-pet.bounds.height)<0.5,"Mirroring moved artwork out of its window: \(frame)")
                records.append(["asset":asset,"seconds":time,"orangePixels":orange,"layerFrame":NSStringFromRect(frame)])
                if let name { try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png")) }
            }
            let walking=await load("clawd-mini-crabwalk.svg")
            for scale in [0.85,1.0,1.6] {
                panel.setContentSize(CGSize(width:120*scale,height:120*scale));pet.layoutSubtreeIfNeeded();art.layoutSubtreeIfNeeded()
                for mirrored in [false,true] {
                    art.setMirrored(mirrored)
                    for time in [0.0,0.5,1,2,3,4] { await sample(walking,"clawd-mini-crabwalk.svg",time) }
                }
            }
            panel.setContentSize(CGSize(width:120,height:120));pet.layoutSubtreeIfNeeded();art.layoutSubtreeIfNeeded();art.setMirrored(false)
            for asset in ClawdIdleRoutine.assets.sorted() {
                let web=await load(asset)
                let duration=ClawdIdleRoutine.allCases.flatMap(\.poses).filter { $0.asset==asset }.map(\.duration).max()!
                for time in [0.0,duration/2,max(0,duration-0.05)] { await sample(web,asset,time,time==0 ? String(asset.dropLast(4)):nil) }
            }
            // Desktop expressions use the call's exact face/pose script. A
            // context change must preserve the live SVG body and WebKit page.
            let expressive=await load("clawd-idle-follow.svg")
            _ = try! await expressive.evaluateJavaScript("window.continuousBody=document.getElementById('body-js');true")
            for expression in [CompanionExpression.curious,.amused,.sad] {
                art.setExpression(expression);await wait(0.26)
                let value=try! await expressive.evaluateJavaScript("({face:window.clawdFace?.name,sameBody:window.continuousBody===document.getElementById('body-js'),eyes:!!document.getElementById('call-eye-gaze')})") as! [String:Any]
                precondition(value["face"] as? String == expression.rawValue && value["sameBody"] as? Bool == true && value["eyes"] as? Bool == true,"Expression reset or replaced the live desktop SVG")
                precondition(art.subviews.compactMap{$0 as? WKWebView}.count == 1)
                await sample(expressive,"clawd-idle-follow.svg",0.4,"desktop-"+expression.rawValue)
            }
            let carried=await load("clawd-mini-idle.svg")
            let carriedFace=try! await carried.evaluateJavaScript("window.clawdFace?.name") as? String
            precondition(carriedFace == "sad","A body pose change discarded the current contextual face")
            // Prop poses have their own eye rig (including reading glasses).
            // Preserve that drawing and carry the emotion to the next shared rig.
            let reading=await load("clawd-idle-reading.svg")
            let originalReading=try! await reading.evaluateJavaScript("!!document.querySelector('.book') && !!document.querySelector('.eyes-read') && !document.getElementById('call-eye-gaze')") as? Bool
            precondition(originalReading == true,"Contextual faces replaced the reading pose's original props or eye animation")
            let returned=await load("clawd-idle-follow.svg")
            let returnedFace=try! await returned.evaluateJavaScript("window.clawdFace?.name") as? String
            precondition(returnedFace == "sad","A prop pose erased the retained contextual emotion")
            art.setExpression(nil);await wait(0.26)
            let restoredFace=try! await returned.evaluateJavaScript("window.clawdFace?.name") as? String
            precondition(restoredFace == "neutral")
            // Rapid cancellation must not let an obsolete completion remove
            // the final renderer. Old web views must be released after a swap.
            for asset in ["clawd-idle-follow.svg","clawd-idle-look.svg","clawd-mini-crabwalk.svg","clawd-idle-reading.svg"] { art.display(asset,reduced:false) }
            let final=await load("clawd-idle-reading.svg");await sample(final,"clawd-idle-reading.svg",2)
            precondition(art.subviews.compactMap { $0 as? WKWebView }.count==1)
            // A failed pending document must retain the healthy visible actor.
            art.display("clawd-idle-follow.svg",reduced:false)
            let pending=art.subviews.compactMap { $0 as? WKWebView }.first { $0 !== final }!
            art.webView(pending,didFailProvisionalNavigation:nil,withError:NSError(domain:NSURLErrorDomain,code:NSURLErrorCannotOpenFile))
            precondition(art.displayedAsset=="clawd-idle-reading.svg" && final.superview === art)
            // WebKit process loss exposes a bundled native still synchronously.
            art.webViewWebContentProcessDidTerminate(final)
            let fallback=art.subviews.compactMap { $0 as? NSImageView }.first!
            precondition(fallback.image != nil && fallback.alphaValue==1 && fallback.frame.intersects(art.bounds))
            let recovered=await load("clawd-mini-crabwalk.svg");await sample(recovered,"clawd-mini-crabwalk.svg",1)
            precondition(!art.subviews.contains { $0 is NSImageView })
            art.stop();precondition(art.subviews.isEmpty)
            try! JSONSerialization.data(withJSONObject:["frames":records,"ready":ready,"simulatedFailures":failures],options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("verification.json"))
            panel.orderOut(nil)
            print("PASS: \(records.count) native SVG frames; left/right walking at three sizes stays inside window; every idle asset renders through its full cycle; desktop/call expressions retain live SVG identity and survive pose changes; stale swaps, pending failure, process recovery and stop cleanup")
            app.terminate(nil)
        };app.run()
    }
}

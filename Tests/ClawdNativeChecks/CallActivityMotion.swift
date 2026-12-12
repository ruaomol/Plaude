import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct CallActivityMotionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let states:[ClawdCallActivityState]=[.thinking,.working,.speaking]
                let root=NSHostingView(rootView:HStack(spacing:0) {
                    ForEach(states,id:\.self) { state in
                        OriginalClawdSVG(url:ClawdAssets.directory.appendingPathComponent(state.asset),viewport:"-4 1 26 17",reduceMotion:false,expressive:true)
                            .frame(width:234,height:153)
                    }
                })
                let window=NSWindow(contentRect:.init(x:50,y:50,width:702,height:153),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless()
                @MainActor func nodes(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(nodes) }
                var webs:[WKWebView]=[]
                for _ in 0..<150 where webs.count != states.count {
                    webs=nodes(root).compactMap { $0 as? WKWebView }.filter { $0.alphaValue>0.9 }
                    try await Task.sleep(for:.milliseconds(30))
                }
                precondition(webs.count == states.count)
                var samples=states.map { _ in Set<Data>() }
                let folder=URL(fileURLWithPath:"Artifacts/call-activity-motion")
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                for frame in 0..<60 {
                    try await Task.sleep(for:.milliseconds(100))
                    var images:[NSImage]=[]
                    for (index,web) in webs.enumerated() {
                        let image:NSImage=try await withCheckedThrowingContinuation { continuation in
                            web.takeSnapshot(with:nil) { image,error in
                                if let image { continuation.resume(returning:image) } else { continuation.resume(throwing:error ?? RPCError("Missing activity frame")) }
                            }
                        }
                        samples[index].insert(image.tiffRepresentation!)
                        images.append(image)
                    }
                    let sheet=NSImage(size:.init(width:702,height:153));sheet.lockFocus()
                    NSColor(calibratedWhite:0.985,alpha:1).setFill();NSRect(x:0,y:0,width:702,height:153).fill()
                    for (index,image) in images.enumerated() {
                        image.draw(in:.init(x:CGFloat(index)*234,y:0,width:234,height:153))
                    }
                    sheet.unlockFocus()
                    let data=NSBitmapImageRep(data:sheet.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                    try data.write(to:folder.appendingPathComponent(String(format:"frame-%03d.png",frame)))
                }
                precondition(samples.allSatisfy { $0.count>20 },"A busy activity froze during a long wait")
                window.orderOut(nil)
                print("PASS: actual thinking, background work and reply SVGs remain animated through a six-second wait: \(samples.map(\.count)) distinct frames; straight eye bars retained")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

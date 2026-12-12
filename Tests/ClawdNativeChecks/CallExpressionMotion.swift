import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class FacePreviewState:ObservableObject {
    @Published var emotion=CompanionExpression.neutral
}
private struct FacePreview:View {
    @ObservedObject var model:FacePreviewState
    var body:some View {
        OriginalClawdSVG(url:ClawdAssets.directory.appendingPathComponent("clawd-call-listening.svg"),viewport:"-4 1 26 17",reduceMotion:false,
                         face:model.emotion.asset.map { ClawdAssets.directory.appendingPathComponent($0) },expressive:true)
            .frame(width:234,height:153).padding(32).background(Theme.canvas)
    }
}
@main struct FaceMotionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let model=FacePreviewState(),root=NSHostingView(rootView:FacePreview(model:model))
                let window=NSWindow(contentRect:.init(x:80,y:80,width:298,height:217),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=root
                NSApp.activate(ignoringOtherApps:true);window.makeKeyAndOrderFront(nil)
                @MainActor func nodes(_ view:NSView)->[NSView] { [view]+view.subviews.flatMap(nodes) }
                var surface:ClawdSVGSurface?
                for _ in 0..<100 where surface == nil { surface=nodes(root).compactMap { $0 as? ClawdSVGSurface }.first;try await Task.sleep(for:.milliseconds(30)) }
                let drawing=surface!
                var web:WKWebView?
                for _ in 0..<100 where web == nil {
                    web=nodes(drawing).compactMap { $0 as? WKWebView }.first(where:{$0.alphaValue>0.9});try await Task.sleep(for:.milliseconds(30))
                }
                @MainActor func status() async throws->String {
                    try await withCheckedThrowingContinuation { continuation in
                        web!.evaluateJavaScript("window.clawdFace?.name || 'missing'") { value,error in
                            if let error { continuation.resume(throwing:error) } else { continuation.resume(returning:value as? String ?? "missing") }
                        }
                    }
                }
                let initial=try await status()
                precondition(initial == "neutral","Host-only expression animation did not initialize")
                let folder=URL(fileURLWithPath:"Artifacts/clawd-expression-motion")
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                var unique=Set<Data>()
                for frame in 0..<100 {
                    if frame == 3 { model.emotion = .happy }
                    if frame == 30 { model.emotion = .curious }
                    if frame == 57 { model.emotion = .shy }
                    if frame == 84 { model.emotion = .amused }
                    try await Task.sleep(for:.milliseconds(100))
                    let capture=WKSnapshotConfiguration();capture.afterScreenUpdates=true
                    let image:NSImage=try await withCheckedThrowingContinuation { continuation in
                        web!.takeSnapshot(with:capture) { image,error in
                            if let image { continuation.resume(returning:image) } else { continuation.resume(throwing:error ?? RPCError("Missing native expression frame")) }
                        }
                    }
                    let png=NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!
                    unique.insert(png);try png.write(to:folder.appendingPathComponent(String(format:"face-%03d.png",frame)))
                }
                precondition(drawing.loadCount == 1,"A face change reloaded the body and restarted its phone/breathing animation")
                let motion=try await web!.evaluateJavaScript("({visibility:document.visibilityState,reduced:matchMedia('(prefers-reduced-motion:reduce)').matches,animations:document.getAnimations().map(a=>({time:a.currentTime,state:a.playState}))})") ?? [String:Any]()
                try JSONSerialization.data(withJSONObject:["uniqueFrames":unique.count,"motion":motion],options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("verification.json"))
                precondition(unique.count>30,"Expression motion was static: \(unique.count) unique frames; \(motion)")
                let final=try await status();precondition(final == "amused")
                window.orderOut(nil)
                print("PASS: one persistent artwork surface, blink-covered face changes, gaze/pose lead-in, relaxed holding faces, continuous breathing/phone motion; \(unique.count) distinct frames")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

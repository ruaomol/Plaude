import AppKit
import SwiftUI
import WebKit
import ImageIO
import UniformTypeIdentifiers
import PiKit
@testable import Plaude

private struct SideArtworkScene:View {
    var body:some View {
        VStack(spacing:8) {
            ForEach([ClawdCallIslandPlacement.Edge.left,.right],id:\.rawValue) { edge in
                HStack(spacing:8) {
                    ForEach(ClawdScreenMotion.allCases,id:\.rawValue) { state in
                        VStack(spacing:3) {
                            OriginalClawdSVG(url:ClawdAssets.directory.appendingPathComponent(ClawdCallSideArtwork.asset(edge:edge)),viewport:"-3 1 21 18",reduceMotion:false,pose:state.rawValue)
                                .frame(width:64,height:76)
                            Text(state.rawValue).font(.system(size:9)).foregroundStyle(.secondary)
                        }.frame(width:72,height:96)
                    }
                }
            }
        }.padding(12).background(Theme.canvas)
    }
}

@main struct SideIslandArtworkChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await run()
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }

    @MainActor static func run() async throws {
        let folder=URL(fileURLWithPath:"Artifacts/side-island-portrait-20261117")
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        precondition(ClawdCallSideArtwork.state(activity:.receiving,speaking:false,background:false) == .listening)
        precondition(ClawdCallSideArtwork.state(activity:.thinking,speaking:false,background:false) == .focusing)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:true,background:false) == .speaking)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:false,background:true) == .guiding)
        precondition(ClawdCallSideArtwork.state(activity:.listening,speaking:false,background:false,opening:true) == .opening)
        let host=NSHostingView(rootView:SideArtworkScene())
        let window=NSWindow(contentRect:CGRect(x:100,y:150,width:496,height:224),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.contentView=host;window.orderFrontRegardless();defer { window.orderOut(nil) }
        func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
        var ready=false
        for _ in 0..<300 {
            let all=webs(host)
            if all.count == 12 {
                var count=0
                for web in all where (try? await web.evaluateJavaScript("!!document.querySelector('svg[data-side-edge]') && document.getAnimations().length>0")) as? Bool == true { count+=1 }
                if count == 12 { ready=true;break }
            }
            try await Task.sleep(for:.milliseconds(20))
        }
        guard ready else { throw RPCError("Vertical artwork did not load as twelve animated native SVG surfaces") }
        func rigs(_ view:NSView)->[ClawdSVGSurface] { (view as? ClawdSVGSurface).map{[$0]} ?? view.subviews.flatMap(rigs) }
        let surfaces=rigs(host)
        let loads=surfaces.map(\.loadCount)
        for web in webs(host) { _=try await web.evaluateJavaScript("window.sideRig=document.querySelector('svg[data-side-edge]');void 0") }
        var interpolating=false
        for state in ClawdScreenMotion.allCases {
            for surface in surfaces { surface.pose=state.rawValue;surface.updatePose() }
            try await Task.sleep(for:.milliseconds(65))
            for web in webs(host) {
                let moving=try await web.evaluateJavaScript("document.getAnimations().some(a=>a.transitionProperty==='transform'&&a.effect.target.id==='side-grip'&&a.playState==='running')")
                interpolating = interpolating || moving as? Bool == true
            }
        }
        precondition(surfaces.map(\.loadCount) == loads,"Changing pose reloaded the SVG and restarted its animation phase")
        precondition(interpolating,"Pose changes jumped instead of interpolating the actual grip transform")
        for web in webs(host) {
            let retained=try await web.evaluateJavaScript("window.sideRig===document.querySelector('svg[data-side-edge]')")
            precondition(retained as? Bool == true,"Pose transition replaced the live SVG document")
        }
        for (index,surface) in surfaces.enumerated() { surface.pose=ClawdScreenMotion.allCases[index % 6].rawValue;surface.updatePose() }
        try await Task.sleep(for:.milliseconds(500))
        for web in webs(host) {
            let valid=try await web.evaluateJavaScript("!!document.querySelector('#side-grip circle') && !!document.querySelector('#side-attention')")
            precondition(valid as? Bool == true)
        }
        let movie=CGImageDestinationCreateWithURL(folder.appendingPathComponent("side-artwork-motion.gif") as CFURL,UTType.gif.identifier as CFString,12,nil)!
        CGImageDestinationSetProperties(movie,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
        for frame in 0..<12 {
            for web in webs(host) { _=try await web.evaluateJavaScript("document.getAnimations().forEach(a=>{a.pause();a.currentTime=\(frame*260+100)});void 0") }
            try await Task.sleep(for:.milliseconds(30))
            host.layoutSubtreeIfNeeded();host.displayIfNeeded()
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!
            host.cacheDisplay(in:host.bounds,to:bitmap)
            CGImageDestinationAddImage(movie,bitmap.cgImage!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:0.13]] as CFDictionary)
            if frame == 4 { try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("side-artwork-states.png")) }
        }
        precondition(CGImageDestinationFinalize(movie))
        print("PASS: two magnifier rigs, six pose targets in native WebKit, no reload across rapid pose reversals, original proportions and continuous CSS animation")
    }
}

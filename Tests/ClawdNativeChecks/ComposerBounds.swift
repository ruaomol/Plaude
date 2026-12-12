import AppKit
import PiKit
@testable import Plaude

/// Check the real compact composer, including the call/mic/send toolbar, at
/// supported pet scales. No gateway, microphone or persistent settings.
@main struct ComposerBoundsChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let folder=URL(fileURLWithPath:"Artifacts/composer-clipping")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let suite="local.plaude.composer-bounds."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let store=AppStore(starting:false,defaults:defaults);store.isConnected=true
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true;prefs.motion="reduced";prefs.clawdSounds=false
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            @MainActor func wait() async { try! await Task.sleep(for:.milliseconds(180)) }
            @MainActor func find(_ view:NSView)->ComposerTextView? { (view as? ComposerTextView) ?? view.subviews.lazy.compactMap { find($0) }.first }
            var measurements:[[String:Any]]=[]
            var failures:[String]=[]
            await wait();controller.showQuickChat();await wait()
            let bubble=app.windows.first { $0.identifier?.rawValue=="PlaudeClawdBubble" } as! ClawdBubbleWindow
            for scale in [0.85,1.0,1.6] {
                prefs.desktopClawdScale=scale;await wait();controller.showQuickChat();await wait()
                // Exercise a wrapped production placeholder deterministically,
                // rather than relying on whichever short home copy was picked.
                if scale == 1 {
                    for _ in 0..<40 {
                        if ClawdBubblePages.textWidth(controller.quickPlaceholder,size:bubble.model.metrics.font)>bubble.model.metrics.textWidth { break }
                        controller.selectConversation(.newChat);await wait()
                    }
                    precondition(ClawdBubblePages.textWidth(controller.quickPlaceholder,size:bubble.model.metrics.font)>bubble.model.metrics.textWidth)
                }
                let root=bubble.contentView!;root.layoutSubtreeIfNeeded()
                let editor=find(root)!,scroll=editor.enclosingScrollView!,m=bubble.model.metrics
                let rect=root.convert(scroll.bounds,from:scroll),left:CGFloat=3+m.padding,right=bubble.frame.width-left
                let clipped=rect.minX<left-0.5 || rect.maxX>right+0.5
                let placeholderHeight=ClawdBubblePages.height(editor.placeholder,size:m.font,width:scroll.contentSize.width)+editor.textContainerInset.height*2
                precondition(editor.bounds.height>=placeholderHeight-0.5,"Wrapped placeholder is clipped by the native document")
                measurements.append(["scale":scale,"textWidth":m.textWidth,"scrollFrame":NSStringFromRect(rect),"contentLeft":left,"contentRight":right,"clipped":clipped,"placeholder":editor.placeholder,"placeholderHeight":placeholderHeight,"documentHeight":editor.bounds.height])
                if clipped { failures.append("scale \(scale): editor \(rect) outside \(left)...\(right)") }
                let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!;root.cacheDisplay(in:root.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("scale-\(scale).png"))
            }
            try! JSONSerialization.data(withJSONObject:measurements,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("bounds.json"))
            controller.stop();defaults.removePersistentDomain(forName:suite)
            if !failures.isEmpty { print(failures.joined(separator:"\n"));fflush(stdout);fatalError("Compact toolbar squeezed the editor past its clipping boundary") }
            print("PASS: complete editor width inside the shared bubble viewport at small, normal and large pet scales")
            app.terminate(nil)
        };app.run()
    }
}

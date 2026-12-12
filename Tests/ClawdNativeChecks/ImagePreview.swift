import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ImagePreviewChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let suite="local.plaude.image-preview."+UUID().uuidString
                let defaults=UserDefaults(suiteName:suite)!
                defer { defaults.removePersistentDomain(forName:suite) }
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:folder) }
                let url=URL(fileURLWithPath:"Artifacts/call-expressions.png"),file=LocalArtifact(url:url)!
                let original=try Data(contentsOf:url)
                let thumbnail=await AttachmentImageSource.load(file,maximum:480)
                precondition(thumbnail?.size == CGSize(width:480,height:192),"The thumbnail did not preserve the original picture ratio")
                let after=try Data(contentsOf:url)
                precondition(after == original,"Preview decoding changed the attachment")
                let landscape=AttachmentImageLayout.fit(.init(width:2400,height:1200),in:.init(width:1200,height:800))
                precondition(landscape == .init(width:900,height:450))
                let portrait=AttachmentImageLayout.fit(.init(width:1200,height:2400),in:.init(width:1200,height:800))
                precondition(portrait == .init(width:280,height:560))
                precondition(AttachmentImageLayout.fit(.init(width:100,height:80),in:.init(width:1200,height:800)) == .init(width:100,height:80),"A small image was enlarged before zoom")
                let edge=AttachmentImageLayout.pan(.init(width:9999,height:-9999),image:landscape,zoom:3,viewport:.init(width:1200,height:800))
                precondition(edge == .init(width:750,height:-275),"Panning allowed the image to be lost outside the viewport")
                let copy=folder.appendingPathComponent("second.png");try original.write(to:copy)
                let second=LocalArtifact(url:copy)!
                let text=folder.appendingPathComponent("notes.txt");try Data("notes".utf8).write(to:text)
                let document=LocalArtifact(url:text)!
                let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
                store.presentAttachment(second,related:[file,document,second,file])
                precondition(store.attachmentPreview == second && store.attachmentPreviewImages == [file,second],"Image navigation crossed documents or repeated entries")
                let root=NSHostingView(rootView:ZStack {
                    Theme.canvas
                    AttachmentImagePreview(file:second,images:store.attachmentPreviewImages)
                }.environmentObject(store))
                let window=NSWindow(contentRect:.init(x:50,y:50,width:1000,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless()
                try await Task.sleep(for:.milliseconds(700))
                root.layoutSubtreeIfNeeded();root.displayIfNeeded()
                let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
                root.cacheDisplay(in:root.bounds,to:bitmap)
                try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/image-preview.png"))
                window.orderOut(nil)
                print("PASS: direct image decoding, preserved attachment bytes/ratio, landscape and portrait fit, small-image scale, bounded zoom pan, scoped image gallery and native lightbox rendering")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
}

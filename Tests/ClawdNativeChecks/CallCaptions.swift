import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct CallCaptionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            let source=String(repeating:"这是电话里的一段长回复。English words stay whole. 👩🏽‍💻 e\u{301}。",count:12)
            for width:CGFloat in [224,296,480] {
                let pages=ClawdReplyPages();pages.update(source,id:"call",font:18,width:width,height:100,nativeFont:Theme.nsSerif(18),lineSpacing:5)
                var joined=pages.text
                while pages.hasNext {
                    precondition(ClawdBubblePages.height(pages.text,size:18,width:width,nativeFont:Theme.nsSerif(18),lineSpacing:5)<=100)
                    pages.next();joined += pages.text
                }
                precondition(joined==source,"Call paging dropped or duplicated source text")
            }
            let folder=URL(fileURLWithPath:"Artifacts/clawd-call-captions")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let root=NSHostingView(rootView:ClawdCallCaption(text:String(source.prefix(180)),streaming:true,reduced:false).frame(width:296,height:132).padding(24).background(Theme.canvas))
            let window=NSWindow(contentRect:CGRect(x:80,y:120,width:344,height:180),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless()
            var images=Set<Data>()
            var captions=Set<String>()
            func nodes(_ object:Any)->[NSObject] {
                guard let node=object as? NSObject else { return [] }
                let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
                return [node]+(children ?? []).flatMap(nodes)
            }
            for i in 0..<36 {
                try! await Task.sleep(for:.milliseconds(250))
                root.layoutSubtreeIfNeeded();root.displayIfNeeded();let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
                root.cacheDisplay(in:root.bounds,to:bitmap)
                let png=bitmap.representation(using:.png,properties:[:])!;images.insert(png)
                for node in nodes(root) where node.responds(to:NSSelectorFromString("accessibilityIdentifier")) && node.value(forKey:"accessibilityIdentifier") as? String == "clawd.call.caption" {
                    if let label=(node.value(forKey:"accessibilityLabel") as? String ?? node.value(forKey:"accessibilityValue") as? String),!label.isEmpty { captions.insert(label) }
                }
                try! png.write(to:folder.appendingPathComponent(String(format:"page-%02d.png",i)))
            }
            precondition(captions.count>=2 && images.count>=2,"Long captions did not replace/fade: \(captions.count) pages, \(images.count) images")
            window.orderOut(nil)
            print("PASS: three native serif viewport widths, exact Unicode preservation, bounded pages and native sequential fade/replacement")
            app.terminate(nil)
        };app.run()
    }
}

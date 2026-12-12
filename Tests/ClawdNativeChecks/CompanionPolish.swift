import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct CompanionPolishChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.polish."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"));store.isConnected=true
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true;prefs.clawdSounds=false;prefs.motion="system"
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,pointerLocation:{.zero})
            try! await Task.sleep(for:.milliseconds(180))
            let petPanel=app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
            let pet=petPanel.contentView as! ClawdDesktopHitView
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(240))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            @MainActor func find<T:NSView>(_ type:T.Type,_ root:NSView)->T? {
                if let view=root as? T { return view };return root.subviews.lazy.compactMap { find(type,$0) }.first
            }
            @MainActor func capture(_ name:String) {
                let view=bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
                let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                view.cacheDisplay(in:view.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/"+name+".png"))
            }
            precondition(ClawdTypography.nsFont(12).fontName == Theme.nsSans(12).fontName && ClawdTypography.nsFont(12).fontName != ClawdTypography.pixelFont(12).fontName,"Companion text is not using the main native UI face")
            controller.showConversationMenu();try! await Task.sleep(for:.milliseconds(220));capture("native-conversation-menu")
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(180))
            if let event=NSEvent.mouseEvent(with:.rightMouseDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:petPanel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:1) {
                pet.onMenu?(event);try! await Task.sleep(for:.milliseconds(220));capture("native-context-menu")
                bubble.dismissInteraction();controller.showQuickChat();try! await Task.sleep(for:.milliseconds(180))
            }
            let initial=find(ComposerTextView.self,bubble.contentView!)!
            let catalog=HomeCopy.catalog(for:store.interfaceLocale)
            precondition(catalog.chatPrompts.map(\.text).contains(initial.placeholder),"Pet placeholder is outside the main app's prompt pool")
            initial.inputContext?.discardMarkedText();initial.unmarkText()
            controller.quickDraft=(0..<8).map { "第\($0)行，文字应在边缘渐隐" }.joined(separator:"\n")
            try! await Task.sleep(for:.milliseconds(220));capture("polish-input-fade")
            let scroll=initial.enclosingScrollView!
            precondition(scroll.documentView!.frame.height>scroll.documentVisibleRect.height && scroll.hasVerticalScroller,"Long input did not scroll: text=\(initial.string), marked=\(initial.hasMarkedText()), used=\(scroll.documentView!.frame.height), viewport=\(scroll.documentVisibleRect.height)")

            // Sample the same mask independently of its text/chrome: bottom ink
            // must have partial alpha before reaching the viewport boundary.
            let mask=NSHostingView(rootView:Color.black.frame(width:120,height:40).modifier(ClawdTextOverflowFade(edges:.init(bottom:true),depth:12)))
            mask.frame=CGRect(x:0,y:0,width:120,height:40);mask.layoutSubtreeIfNeeded()
            let bitmap=mask.bitmapImageRepForCachingDisplay(in:mask.bounds)!
            mask.cacheDisplay(in:mask.bounds,to:bitmap)
            let x=bitmap.pixelsWide/2,h=bitmap.pixelsHigh
            let middle=bitmap.colorAt(x:x,y:h/2)!.alphaComponent
            let edge=bitmap.colorAt(x:x,y:h-2)!.alphaComponent
            let shoulder=bitmap.colorAt(x:x,y:h-12)!.alphaComponent
            precondition(middle>0.95 && edge<0.2 && shoulder>edge && shoulder<middle,"Text viewport still clips instead of fading")

            let draft=controller.quickDraft
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(65))
            precondition(bubble.isClosingConversation && bubble.alphaValue>0 && bubble.alphaValue<1,"Close has no fade-out")
            try! await Task.sleep(for:.milliseconds(170))
            precondition(!bubble.isVisible && !bubble.isComposing && controller.quickDraft==draft,"Double-click did not hide the whole input or preserve its draft")
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(200))
            precondition(bubble.isVisible && bubble.isComposing && controller.quickDraft==draft)
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(35));pet.onDoubleClick?()
            try! await Task.sleep(for:.milliseconds(230))
            precondition(bubble.isVisible && bubble.isComposing && bubble.alphaValue==1,"Stale fade completion hid a reopened conversation")
            pet.onDoubleClick?();try! await Task.sleep(for:.milliseconds(220))

            let body=CGRect(x:petPanel.frame.midX-20,y:petPanel.frame.midY-10,width:40,height:20),screen=NSScreen.main!.visibleFrame
            bubble.present(.init(id:"pop-book",kind:.daydream,text:"",dream:.book),revealed:"",near:body,screen:screen,owner:petPanel,reduced:false)
            precondition(!bubble.ignoresMouseEvents,"Idle thought is not clickable")
            bubble.model.popThought?()
            precondition(bubble.model.poppingThought)
            try! await Task.sleep(for:.milliseconds(70));capture("polish-thought-pop")
            try! await Task.sleep(for:.milliseconds(180))
            precondition(!bubble.isVisible && !bubble.model.poppingThought)
            let readyDeadline=ProcessInfo.processInfo.systemUptime+2
            while pet.artwork.displayedAsset != "clawd-dizzy.svg",ProcessInfo.processInfo.systemUptime<readyDeadline { try! await Task.sleep(for:.milliseconds(40)) }
            precondition(pet.artwork.displayedAsset == "clawd-dizzy.svg","Popping a thought did not use the original dizzy SVG")
            bubble.present(.init(id:"work",kind:.status,text:"",icon:.think),revealed:"",near:body,screen:screen,owner:petPanel,reduced:true)
            bubble.model.popThought?()
            precondition(bubble.model.content?.id == "work" && !bubble.model.poppingThought,"A real task status was popped")

            let pages=ClawdReplyPages(),m=ClawdSurfaceMetrics()
            let long=(0..<6000).map { "第\($0)页线索，中文 English e\u{301} 👩🏽‍💻。\n" }.joined()
            let start=ProcessInfo.processInfo.systemUptime
            pages.update(long,id:"long",font:m.font,width:m.textWidth,height:96)
            let firstMS=(ProcessInfo.processInfo.systemUptime-start)*1000
            var joined=pages.text,count=1
            while pages.hasNext {
                pages.next();joined += pages.text;count += 1
                precondition(ClawdBubblePages.height(pages.text,size:m.font,width:m.textWidth)<=96)
            }
            precondition(joined==long && count>100 && pages.consumedUTF16==(long as NSString).length,"Lazy pagination lost Unicode or long-response content")
            pages.previous();let saved=pages.text
            pages.update(long+"新增结尾",id:"long",font:m.font,width:m.textWidth,height:96)
            precondition(pages.text==saved,"Streaming changed an already-read page")
            precondition(firstMS<80,"First page measured the entire long reply")
            let source="交付 [报告](/Users/example/with space/report.md)\n```swift\nlet emoji = \"👩🏽‍💻\"\n```\n[网页](https://example.com)\n"+long
            pages.update(source,id:"delivery",font:m.font,width:m.textWidth,height:96)
            joined=pages.text
            while pages.hasNext { pages.next();joined += pages.text }
            precondition(joined=="交付 报告\n```swift\nlet emoji = \"👩🏽‍💻\"\n```\n[网页](https://example.com)\n"+long && !joined.contains("/Users/example"),"File display normalization leaked a path or discarded code/Unicode")
            controller.stop();defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: shared native CDS typography, shared HomeCopy placeholder, overflow alpha fade, double-click show/hide with interruptible fade and drafts, thought pop/original dizzy asset, \(count) lazy Unicode pages without loss; first page \(firstMS) ms")
            app.terminate(nil)
        };app.run()
    }
}

import AppKit
import PiKit
@testable import Plaude

@main struct AnimatedAnchorChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.animated-anchor."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let screen=NSScreen.main!.visibleFrame
            defaults.set([screen.midX-60,screen.minY+160],forKey:"desktopClawdPosition")
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true
            let store=AppStore(starting:false,defaults:defaults);store.mode = .code;store.isConnected=true
            // An unrelated hidden main-composer draft must not suppress replies
            // from the detached companion (QuickEntry also checks preservation).
            store.draft="保留主窗口草稿"
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults)
            try! await Task.sleep(for:.milliseconds(350))
            controller.showQuickChat()
            let panel=app.windows.first { $0.identifier?.rawValue == "PlaudeDesktopClawd" }!
            let pet=panel.contentView as! ClawdDesktopHitView
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            precondition(bubble.isVisible && bubble.isComposing)
            pet.artwork.display("clawd-happy.svg",reduced:false)
            for _ in 0..<30 {
                if pet.artwork.displayedAsset == "clawd-happy.svg" { break }
                try! await Task.sleep(for:.milliseconds(100))
            }
            precondition(pet.artwork.displayedAsset == "clawd-happy.svg","Jump SVG did not load")
            var bodyTops:[CGFloat]=[],bubbleBottoms:[CGFloat]=[]
            for _ in 0..<50 {
                try! await Task.sleep(for:.milliseconds(34))
                guard let rect=pet.artwork.animatedBodyRect else { preconditionFailure("No animated body sample") }
                let body=panel.convertToScreen(pet.convert(rect,from:pet.artwork))
                bodyTops.append(body.maxY);bubbleBottoms.append(bubble.frame.minY)
                precondition(bubble.frame.minY >= body.maxY-1,"Bubble covered jumping Clawd: \(bubble.frame) vs \(body)")
                precondition(abs(bubble.frame.minY-body.maxY) < 3,"Bubble lost animated anchor")
            }
            precondition(bodyTops.max()!-bodyTops.min()! > 20 && bubbleBottoms.max()!-bubbleBottoms.min()! > 20,"Bubble motion ranges body=\(bodyTops.min()!)...\(bodyTops.max()!), bubble=\(bubbleBottoms.min()!)...\(bubbleBottoms.max()!)")
            pet.artwork.setPaused(true)
            pet.artwork.pose(tilt:0)
            let before=bubble.frame.minY
            pet.artwork.pose(tilt:0,lift:7)
            precondition(abs(bubble.frame.minY-before-7) < 1,"Native lift did not carry the bubble")
            pet.artwork.pose(tilt:0)
            let originalHeight=bubble.frame.height
            bubble.showMenu([.init(id:"chat",title:"快捷对话",icon:.think,symbol:.chat,perform:{}),.init(id:"main",title:"打开 Plaude",icon:.workspace,symbol:.window,perform:{}),.init(id:"settings",title:"桌宠设置…",icon:.context,symbol:.settings,perform:{}),.init(id:"hide",title:"隐藏桌宠",icon:.rest,symbol:.hide,perform:{})])
            let startHeight=bubble.frame.height
            try! await Task.sleep(for:.milliseconds(75))
            let middleHeight=bubble.frame.height
            try! await Task.sleep(for:.milliseconds(180))
            precondition(abs(startHeight-originalHeight)<=2 && middleHeight>startHeight && middleHeight<bubble.frame.height,"Size transition: original=\(originalHeight), start=\(startHeight), middle=\(middleHeight), end=\(bubble.frame.height), reduced=\(bubble.model.reduced), menu=\(bubble.isMenuPresented)")
            bubble.dismissInteraction();try! await Task.sleep(for:.milliseconds(240))
            precondition(bubble.isComposing && abs(bubble.frame.height-originalHeight)<1,"Menu transition lost input or attachment")
            // The upstream accessory anchor includes the headphones above the
            // torso. A live body-only rectangle would let the bubble cover it.
            pet.artwork.display("clawd-headphones-groove.svg",reduced:false)
            for _ in 0..<30 {
                if pet.artwork.displayedAsset == "clawd-headphones-groove.svg" { break }
                try! await Task.sleep(for:.milliseconds(60))
            }
            try! await Task.sleep(for:.milliseconds(120))
            precondition(pet.artwork.animatedBodyRect?.minY ?? 120 < 80,"Accessory anchor was excluded from the visible character")
            controller.stop();defaults.removePersistentDomain(forName:suite)
            print("PASS: live unmodified SVG bounce sampled across 50 frames; no body occlusion; same bubble follows jump/native lift; anchored smooth menu/input resize")
            app.terminate(nil)
        }
        app.run()
    }
}

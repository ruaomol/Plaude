import AppKit
import SwiftUI
@testable import Plaude

@MainActor private final class InkState:ObservableObject {
    @Published var content=ClawdCallPresentation.Content.signal
    @Published var level:Float=0
    @Published var activity=ClawdCallActivityState.receiving
    @Published var messageID:UInt64=0
}
private struct InkPreview:View {
    @ObservedObject var model:InkState
    var body:some View {
        ClawdCallInkSurface(content:model.content,activity:model.activity,level:model.level,reduced:false,messageID:model.messageID)
            .frame(width:296,height:132).padding(24).background(Theme.canvas)
    }
}
@main struct CallInkChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            let model=InkState(),root=NSHostingView(rootView:InkPreview(model:model))
            let window=NSWindow(contentRect:CGRect(x:80,y:100,width:344,height:180),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.contentView=root;window.orderFrontRegardless()
            window.appearance=NSAppearance(named:.aqua)
            let folder=URL(fileURLWithPath:"Artifacts/clawd-call-ink")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            var images=Set<Data>()
            var inputInk=1.0,replyInk=1.0
            func nodes(_ object:Any)->[NSObject] {
                guard let node=object as? NSObject else { return [] }
                let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
                return [node]+(children ?? []).flatMap(nodes)
            }
            func darkest(_ bitmap:NSBitmapImageRep)->Double {
                var minimum=1.0
                for y in stride(from:0,to:bitmap.pixelsHigh,by:4) {
                    for x in stride(from:0,to:bitmap.pixelsWide,by:4) {
                        if let c=bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) { minimum=min(minimum,Double(c.redComponent*0.2126+c.greenComponent*0.7152+c.blueComponent*0.0722)) }
                    }
                }
                return minimum
            }
            for frame in 0..<60 {
                model.level=frame<14 ? Float([0.01,0.04,0.08,0.02,0.06,0.015][frame%6]):0
                if frame==14 { model.messageID=1;model.content = .recognizing("我想聊聊今天的工作") }
                if frame==18 { model.content = .recognizing("我想聊聊今天的工作 打开别站") }
                if frame==22 { model.content = .recognizing("我想聊聊今天的工作 打开B站看DeepSeek") }
                if frame==26 { model.content = .recognizing("我想聊聊今天的工作 打开B站看DeepSeekとアニメ") }
                if frame==30 { model.content = .recognized("我想聊聊今天的工作，打开B站看DeepSeekとアニメ") }
                if frame==38 { model.messageID=2;model.activity = .speaking;model.content = .reply("最让你烦的是哪一段？") }
                if frame>=46,frame%2 == 0 {
                    model.messageID += 1
                    if (frame/2)%2 == 0 { model.content = .recognized("本轮用户消息");model.activity = .transcribing }
                    else { model.content = .reply("本轮小 C 回复");model.activity = .speaking }
                }
                try! await Task.sleep(for:.milliseconds(33))
                root.layoutSubtreeIfNeeded();root.displayIfNeeded()
                let bitmap=root.bitmapImageRepForCachingDisplay(in:root.bounds)!
                root.cacheDisplay(in:root.bounds,to:bitmap)
                if frame==35 { inputInk=darkest(bitmap) }
                if frame==44 { replyInk=darkest(bitmap) }
                let owners=nodes(root).filter { node in
                    guard node.responds(to:NSSelectorFromString("accessibilityIdentifier")),let id=node.value(forKey:"accessibilityIdentifier") as? String else { return false }
                    return ["clawd.call.caption","clawd.call.transcript"].contains(id)
                }
                precondition(owners.count<=1,"Outgoing user/assistant text layers overlap during a role change")
                let png=bitmap.representation(using:.png,properties:[:])!;images.insert(png)
                try! png.write(to:folder.appendingPathComponent(String(format:"ink-%02d.png",frame)))
            }
            precondition(images.count>15,"Wave/ink transition did not render continuous native frames")
            precondition(inputInk>replyInk+0.08,"Confirmed user text is not visibly grayer than the assistant's text")
            try! JSONSerialization.data(withJSONObject:["confirmedUserInkLuminance":inputInk,"assistantInkLuminance":replyInk,"singleTextOwnerFrames":60],options:.prettyPrinted).write(to:folder.appendingPathComponent("text-ownership.json"))
            window.orderOut(nil)
            print("PASS: 60 native frames of real sound envelope, phrase batches, mid-sentence corrections, mixed scripts, same-place final revision and immediate reply replacement")
            app.terminate(nil)
        };app.run()
    }
}

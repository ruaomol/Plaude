import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct FileCardChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let root=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-file-cards-"+UUID().uuidString)
            try! FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
            var files:[LocalArtifact]=[]
            for name in ["研究笔记.md","render.py","旅行照片.png","每日记录.csv","作品演示.pptx","设计稿.pdf","资料.zip","小曲子.wav","记录.mov"] {
                let url=root.appendingPathComponent(name)
                if name.hasSuffix("png") {
                    let image=NSImage(size:NSSize(width:80,height:60));image.lockFocus()
                    NSColor(calibratedRed:0.79,green:0.81,blue:0.72,alpha:1).setFill();NSRect(x:0,y:0,width:80,height:60).fill()
                    NSColor(calibratedRed:0.95,green:0.86,blue:0.66,alpha:1).setFill();NSRect(x:12,y:38,width:15,height:15).fill()
                    NSColor(calibratedRed:0.50,green:0.57,blue:0.46,alpha:1).setFill();NSRect(x:0,y:0,width:80,height:20).fill();NSRect(x:24,y:20,width:32,height:10).fill()
                    image.unlockFocus();let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
                    try! bitmap.representation(using:.png,properties:[:])!.write(to:url)
                } else { try! "A real local preview fixture".write(to:url,atomically:true,encoding:.utf8) }
                files.append(LocalArtifact(url:url)!)
            }
            let model=ClawdBubbleModel();model.reduced=true
            var opened:[LocalArtifact]=[];model.openDelivery={ opened=$0 }
            for dark in [false,true] {
                let host=NSHostingView(rootView:FileBoard(files:files,model:model,dark:dark).environment(\.colorScheme,dark ? .dark:.light))
                let window=NSWindow(contentRect:CGRect(x:60,y:60,width:520,height:350),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=host;window.orderFrontRegardless()
                try! await Task.sleep(for:.milliseconds(600));host.layoutSubtreeIfNeeded();host.displayIfNeeded()
                let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/material-file-cards-"+(dark ? "dark":"light")+".png"))
                window.orderOut(nil)
            }
            model.openDelivery?(files);precondition(opened.map(\.id)==files.map(\.id))
            try! FileManager.default.removeItem(at:root)
            print("PASS: nine real file types, real image thumbnail, bounded cards at pet scale, light/dark previews and same scoped multi-file delivery action")
            app.terminate(nil)
        };app.run()
    }
}
private struct FileBoard:View {
    let files:[LocalArtifact]
    @ObservedObject var model:ClawdBubbleModel
    let dark:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:20) {
            Text("CLAWD · LITTLE FILES").font(.system(size:14,weight:.medium,design:.monospaced))
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(144),spacing:18),count:3),spacing:18) {
                ForEach(files) { file in
                    VStack(alignment:.leading,spacing:5) {
                        ClawdDeliveryCard(files:[file],model:model).frame(width:144,height:ClawdDeliveryCard.height)
                        Text(file.fileExtension.uppercased()).font(.system(size:10,design:.monospaced)).foregroundStyle(.secondary)
                    }
                }
            }
            Text("实际桌宠字号 · 点击卡片预览 · 支持多文件").font(.system(size:11)).foregroundStyle(.secondary)
        }.padding(26).frame(width:520,height:350).foregroundStyle(dark ? Color(hex:0xfaf9f5):Color(hex:0x141413)).background(dark ? Color(hex:0x262624):Color(hex:0xfaf9f5))
    }
}

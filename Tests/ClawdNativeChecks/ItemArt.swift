import AppKit
import SwiftUI
import PiKit
import ImageIO
import UniformTypeIdentifiers
@testable import Plaude

@main struct ItemArtChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let root=URL(fileURLWithPath:"Artifacts/clawd-performance")
            for dream in ClawdDaydream.allCases {
                var frames=Set<String>(),cels=Set<String>()
                for tick in 0..<192 {
                    let layers=ClawdDreamComposition.layers(dream,tick:tick)
                    for layer in layers {
                        precondition(layer.x >= 0 && layer.y >= 0 && layer.x+layer.sprite.width <= 32 && layer.y+layer.sprite.height <= 24,"Sprite escaped stage: \(dream)")
                    }
                    cels.insert(layers.map { $0.sprite.rows.map { String($0) }.joined(separator:"/") }.joined(separator:";"))
                    frames.insert(layers.map { "\($0.x),\($0.y):"+$0.sprite.rows.map { String($0) }.joined(separator:"/") }.joined(separator:";"))
                }
                precondition(frames.count > 1 && cels.count > 2,"Dream has no authored internal animation: \(dream)")
            }
            try! exportMotion(to:root.appendingPathComponent("material-daydreams.gif"))
            for dark in [false,true] {
                let board=NSHostingView(rootView:ItemBoard(dark:dark).environment(\.colorScheme,dark ? .dark : .light))
                let window=NSWindow(contentRect:CGRect(x:100,y:100,width:720,height:480),styleMask:[.borderless],backing:.buffered,defer:false)
                window.isReleasedWhenClosed=false;window.contentView=board;window.orderFrontRegardless()
                try? await Task.sleep(for:.milliseconds(250))
                board.layoutSubtreeIfNeeded();board.displayIfNeeded()
                let bitmap=board.bitmapImageRepForCachingDisplay(in:board.bounds)!
                board.cacheDisplay(in:board.bounds,to:bitmap)
                try! bitmap.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("hand-pixel-items-"+(dark ? "dark":"light")+".png"))
                window.orderOut(nil)
            }
            let attached=NSHostingView(rootView:AttachedItemBoard())
            let preview=NSWindow(contentRect:CGRect(x:100,y:100,width:480,height:190),styleMask:[.borderless],backing:.buffered,defer:false)
            preview.isReleasedWhenClosed=false;preview.contentView=attached;preview.orderFrontRegardless()
            try? await Task.sleep(for:.milliseconds(200))
            attached.layoutSubtreeIfNeeded();attached.displayIfNeeded()
            let bitmap=attached.bitmapImageRepForCachingDisplay(in:attached.bounds)!
            attached.cacheDisplay(in:attached.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:root.appendingPathComponent("hand-pixel-attached-preview.png"))
            preview.orderOut(nil)
            print("PASS: 10 material objects with internal authored cels, 1,920 bounded frames, 12 fps motion preview and light/dark native atlas rendered")
            app.terminate(nil)
        }
        app.run()
    }
}

private struct AttachedItemBoard:View {
    var body:some View {
        VStack(alignment:.leading,spacing:12) {
            Text("实际气泡与原版 Clawd · 本体宽 40 pt").font(.system(size:12)).foregroundStyle(.secondary)
            HStack(alignment:.top,spacing:28) {
                ForEach([ClawdDaydream.music,.coffee,.book,.breeze],id:\.self) { dream in
                    AttachedItem(dream:dream)
                }
            }
        }.padding(24).frame(width:480,height:190).background(Color(hex:0xfaf9f5)).environment(\.colorScheme,.light)
    }
}

private struct AttachedItem:View {
    @StateObject private var model=ClawdBubbleModel()
    let dream:ClawdDaydream
    var body:some View {
        VStack(spacing:2) {
            ClawdCompanionBubble(model:model)
            if let crab=ClawdArtworkSource.image("clawd-static-base.svg") {
                Image(nsImage:crab).resizable().interpolation(.none).frame(width:40,height:128/3)
                    .offset(y:-16).frame(width:40,height:24,alignment:.top).clipped()
            }
        }.onAppear {
            model.width=model.metrics.thoughtSize.width;model.height=model.metrics.thoughtSize.height;model.tailX=model.width/2;model.reduced=true
            model.content = .init(id:dream.rawValue,kind:.daydream,text:"",dream:dream)
        }
    }
}

private struct ItemBoard:View {
    let dark:Bool
    var body:some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                Text("CLAWD · LITTLE DAYDREAMS").font(.system(size:14,weight:.medium,design:.monospaced))
                Spacer()
                ClawdFileArt().frame(width:20,height:24)
                Text("文件卡片").font(.system(size:12))
            }
            LazyVGrid(columns:Array(repeating:GridItem(.fixed(120),spacing:16),count:5),spacing:20) {
                ForEach(ClawdDaydream.allCases,id:\.self) { dream in
                    VStack(spacing:8) {
                        ClawdDaydreamScene(dream:dream,reduced:true).frame(width:104,height:78)
                        Text(dream.rawValue).font(.system(size:11,design:.monospaced)).foregroundStyle(.secondary)
                        ClawdSpriteStage(layers:ClawdDreamComposition.layers(dream,tick:0)).frame(width:48,height:36)
                    }
                }
            }
            Text("逐像素手绘 · 同一像素网格 · 上排放大检查 / 下排实际小尺寸").font(.system(size:12)).foregroundStyle(.secondary)
        }.padding(28).frame(width:720,height:480).foregroundStyle(dark ? Color(hex:0xfaf9f5) : Color(hex:0x141413)).background(dark ? Color(hex:0x262624) : Color(hex:0xfaf9f5))
    }
}

private func exportMotion(to url:URL) throws {
    let width=720,height=260,unit=3
    let destination=CGImageDestinationCreateWithURL(url as CFURL,UTType.gif.identifier as CFString,96,nil)!
    CGImageDestinationSetProperties(destination,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
    for tick in 0..<96 {
        let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red:250/255,green:249/255,blue:245/255,alpha:1));context.fill(CGRect(x:0,y:0,width:width,height:height))
        for (index,dream) in ClawdDaydream.allCases.enumerated() {
            let left=(index%5)*144+24,top=(index/5)*130+18
            for layer in ClawdDreamComposition.layers(dream,tick:tick) {
                for (y,row) in layer.sprite.rows.enumerated() {
                    for (x,pigment) in row.enumerated() {
                        guard let rgb=layer.sprite.palette[pigment] else { continue }
                        context.setFillColor(CGColor(red:Double((rgb>>16)&255)/255,green:Double((rgb>>8)&255)/255,blue:Double(rgb&255)/255,alpha:layer.opacity))
                        context.fill(CGRect(x:left+(layer.x+x)*unit,y:height-top-(layer.y+y+1)*unit,width:unit,height:unit))
                    }
                }
            }
            NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
            let label=NSAttributedString(string:dream.rawValue,attributes:[.font:NSFont.systemFont(ofSize:12),.foregroundColor:NSColor(calibratedRed:0.42,green:0.41,blue:0.38,alpha:1)])
            label.draw(at:CGPoint(x:CGFloat(left+48)-label.size().width/2,y:CGFloat(height-top-96)))
            NSGraphicsContext.restoreGraphicsState()
        }
        CGImageDestinationAddImage(destination,context.makeImage()!,[kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:1.0/12,kCGImagePropertyGIFUnclampedDelayTime:1.0/12]] as CFDictionary)
    }
    precondition(CGImageDestinationFinalize(destination))
}

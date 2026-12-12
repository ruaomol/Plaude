import AppKit
import ImageIO
import UniformTypeIdentifiers
let root=URL(fileURLWithPath:NSHomeDirectory()+"/Library/Application Support/Plaude/Activity/TurnStatus")
let manifest=try JSONSerialization.jsonObject(with:Data(contentsOf:root.appendingPathComponent("manifest.json"))) as! [String:[String:Int]]
for (name,info) in manifest.sorted(by:{$0.key<$1.key}) {
 let image=NSImage(contentsOf:root.appendingPathComponent(name+".svg"))!
 let frames=info["frameCount"]!,w=64,h=64*frames
 let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
 bitmap.size=NSSize(width:w,height:h)
 NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
 image.draw(in:NSRect(x:0,y:0,width:w,height:h),from:.zero,operation:.copy,fraction:1)
 NSGraphicsContext.restoreGraphicsState()
 let data=bitmap.representation(using:.png,properties:[:])!
 try data.write(to:root.appendingPathComponent(name+".png"),options:.atomic)
 print(name,frames,data.count)
}

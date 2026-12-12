import AppKit
import WebKit
import PointTakenInk
@testable import Plaude

@main @MainActor struct RegionAnnotationChecks {
    static func descendants<T>(_ view:NSView,_ type:T.Type)->[T] { (view as? T).map{[$0]} ?? view.subviews.flatMap{descendants($0,type)} }
    static func wait(_ body:() async throws->Bool) async throws {
        for _ in 0..<160 { if try await body() { return };try await Task.sleep(for:.milliseconds(25)) }
        preconditionFailure("Region annotation did not settle")
    }
    static func event(_ type:NSEvent.EventType,_ point:CGPoint,_ view:NSView,flags:NSEvent.ModifierFlags=[])->NSEvent {
        NSEvent.mouseEvent(with:type,location:view.convert(point,to:nil),modifierFlags:flags,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:view.window!.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
    }
    static func drag(_ view:ClawdRegionAnnotation,from:CGPoint,to:CGPoint,flags:NSEvent.ModifierFlags=[]) {
        view.mouseDown(with:event(.leftMouseDown,from,view,flags:flags))
        view.mouseDragged(with:event(.leftMouseDragged,to,view,flags:flags))
        view.mouseUp(with:event(.leftMouseUp,to,view,flags:flags))
    }
    static func png(_ image:CGImage,_ url:URL) throws { try NSBitmapImageRep(cgImage:image).representation(using:.png,properties:[:])!.write(to:url) }
    static func main() async throws {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let window=NSWindow(contentRect:CGRect(x:100,y:100,width:640,height:480),styleMask:[.titled],backing:.buffered,defer:false)
        let canvas=CaptureCanvas(frame:CGRect(x:0,y:0,width:640,height:480));window.contentView=canvas;window.orderBack(nil)
        let pages=descendants(canvas,WKWebView.self);precondition(pages.count==2)
        let confirm=pages[1],overlay=descendants(canvas,ClawdRegionAnnotation.self).first!
        try await wait { (try? await confirm.evaluateJavaScript("!!document.querySelector('#plaude-annotate')")) as? Bool == true }
        canvas.automaticallyAnnotate=true;canvas.allowsTranslation=false
        let loop=(0...60).map { i in CGPoint(x:300+150*cos(Double(i)*2*Double.pi/60),y:230+110*sin(Double(i)*2*Double.pi/60)) }
        canvas.begin(at:loop[0]);for p in loop.dropFirst().dropLast() { canvas.append(p) };canvas.finish(at:loop.last!)
        try await wait {
            let hidden=(try? await confirm.evaluateJavaScript("document.querySelector('#translate').hidden")) as? Bool
            return overlay.annotating && overlay.region?.width==300 && hidden==true
        }
        var received:[String]=[]
        canvas.action={ action,_ in received.append(action);canvas.result(ok:true,action:action) }
        _ = try await confirm.evaluateJavaScript("document.querySelector('#translate').click();true")
        try await Task.sleep(for:.milliseconds(100))
        precondition(received.isEmpty,"Hidden voice translation must also be rejected natively")
        canvas.result(ok:false,message:"")
        let original=overlay.region!
        drag(overlay,from:CGPoint(x:180,y:180),to:CGPoint(x:300,y:180))
        precondition(overlay.ink.strokes.count==1 && overlay.ink.strokes[0].count==2)
        drag(overlay,from:CGPoint(x:190,y:210),to:CGPoint(x:320,y:280),flags:.shift)
        precondition(overlay.ink.strokes.count==2 && overlay.ink.strokes[1].count==10,"Upstream doubled box corners must survive")
        drag(overlay,from:CGPoint(x:210,y:230),to:CGPoint(x:350,y:300),flags:.option)
        precondition(overlay.ink.strokes.count==3 && overlay.ink.strokes[2].count==73)
        overlay.undoMark();precondition(overlay.ink.strokes.count==2)
        let snapshot=canvas.annotationSnapshot()
        let buttons=descendants(overlay,NSButton.self)
        buttons.first{$0.toolTip==InterfaceLanguage.text("调整选区")}!.performClick(nil)
        precondition(overlay.hitTest(CGPoint(x:200,y:200))==nil,"Adjustment must pass to Orb")
        let markPoints=snapshot.strokes
        _ = try await confirm.evaluateJavaScript("const s=document.querySelector('#selection');s.dispatchEvent(new PointerEvent('pointerdown',{button:0,pointerId:31,clientX:300,clientY:230,bubbles:true}));window.dispatchEvent(new PointerEvent('pointermove',{pointerId:31,clientX:330,clientY:250}));window.dispatchEvent(new PointerEvent('pointerup',{pointerId:31}));true")
        try await wait { canvas.region?.minX==original.minX+30 && canvas.region?.minY==original.minY+20 }
        precondition(overlay.ink.strokes==markPoints,"Moving the crop must not move marks to different screen pixels")
        _ = try await confirm.evaluateJavaScript("const h=document.querySelector('.handle-se');h.dispatchEvent(new PointerEvent('pointerdown',{button:0,pointerId:32,clientX:480,clientY:360,bubbles:true}));window.dispatchEvent(new PointerEvent('pointermove',{pointerId:32,clientX:500,clientY:380}));window.dispatchEvent(new PointerEvent('pointerup',{pointerId:32}));true")
        try await wait { canvas.region?.width==original.width+20 }
        precondition(overlay.ink.strokes==markPoints)
        buttons.first{$0.toolTip==InterfaceLanguage.text("自由画笔")}!.performClick(nil)
        precondition(overlay.hitTest(CGPoint(x:220,y:220))===overlay)
        canvas.editable=false
        precondition(overlay.hitTest(CGPoint(x:220,y:220))==nil,"Capture must freeze annotation input")
        let before=snapshot.strokes.count;drag(overlay,from:CGPoint(x:220,y:220),to:CGPoint(x:300,y:250))
        precondition(overlay.ink.strokes.count==before)
        canvas.editable=true

        let context=CGContext(data:nil,width:1280,height:960,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray:1,alpha:1));context.fill(CGRect(x:0,y:0,width:1280,height:960))
        let base=context.makeImage()!,marked=try snapshot.render(base,displaySize:CGSize(width:640,height:480),region:original)
        precondition(marked.width==1280 && marked.height==960)
        let pixels=NSBitmapImageRep(cgImage:marked)
        let orange=pixels.colorAt(x:440,y:360)!.usingColorSpace(.deviceRGB)!
        precondition(abs(orange.redComponent-217/255)<0.03 && abs(orange.greenComponent-119/255)<0.03,"Retina image must put ink at the matching top-left pixel")
        let untouched=pixels.colorAt(x:100,y:360)!.usingColorSpace(.deviceRGB)!
        precondition(untouched.redComponent>0.98 && untouched.greenComponent>0.98)
        try png(marked,folder.appendingPathComponent("marked-retina.png"))
        let clipped=try snapshot.render(base,displaySize:CGSize(width:640,height:480),region:CGRect(x:240,y:120,width:200,height:220))
        let clippedPixels=NSBitmapImageRep(cgImage:clipped)
        precondition(clippedPixels.colorAt(x:400,y:360)!.usingColorSpace(.deviceRGB)!.greenComponent>0.98,"Crop clips ink without shifting its remaining pixels")
        precondition(clippedPixels.colorAt(x:520,y:360)!.usingColorSpace(.deviceRGB)!.greenComponent<0.6)
        try png(clipped,folder.appendingPathComponent("clipped-retina.png"))
        // The delivered image is cropped before drawing. Its nonzero pixel
        // origin must keep the same mark, and dim only outside the selection.
        let outputCrop = CGRect(x: 170, y: 140, width: 840, height: 670)
        let delivered = try snapshot.render(base, displaySize: CGSize(width: 640, height: 480),
                                            region: original, pixelCrop: outputCrop, dimOutside: true)
        precondition(delivered.width == 840 && delivered.height == 670)
        let deliveryPixels = NSBitmapImageRep(cgImage: delivered)
        let retainedMark = deliveryPixels.colorAt(x: 440 - 170, y: 360 - 140)!.usingColorSpace(.deviceRGB)!
        precondition(abs(retainedMark.greenComponent - orange.greenComponent) < 0.02)
        precondition(deliveryPixels.colorAt(x: 20, y: 20)!.usingColorSpace(.deviceRGB)!.greenComponent < 0.6)
        precondition(deliveryPixels.colorAt(x: 400, y: 260)!.usingColorSpace(.deviceRGB)!.greenComponent > 0.98)
        // Original Point Taken's rest fit, not an alternative recognizer.
        let fit=InkStroke(at:CGPoint(x:0,y:0),tool:.free,now:0)
        for i in 1...12 { fit.move(to:CGPoint(x:CGFloat(i*5),y:CGFloat(i%2)),tool:.free,now:Double(i)/30) }
        precondition(fit.checkRest(now:1) && fit.kind=="line")
        let bitmap=canvas.bitmapImageRepForCachingDisplay(in:canvas.bounds)!
        canvas.cacheDisplay(in:canvas.bounds,to:bitmap)
        try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("annotation-controls.png"))
        var cancelled=false;canvas.cancel={cancelled=true}
        overlay.keyDown(with:NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:[],timestamp:0,windowNumber:window.windowNumber,context:nil,characters:"\u{1b}",charactersIgnoringModifiers:"\u{1b}",isARepeat:false,keyCode:53)!)
        precondition(cancelled)
        canvas.end();canvas.reset();precondition(canvas.annotationSnapshot().strokes.isEmpty && !overlay.annotating)
        window.orderOut(nil)
        let report:[String:Any]=["upstreamInkTools":true,"upstreamRestFit":true,"undo":true,"orbMoveAndResizePreserved":true,"displayCoordinatesStayFixed":true,"retinaPixelsPreserved":true,"cropClipsInk":true,"cropThenRenderPreservesInkAndDim":true,"captureLocksInk":true,"voiceTranslationDisabled":true,"escape":true,"resetClearsInk":true]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("region-annotation.json"))
        print("PASS: Point Taken pen/box/ellipse/rest fit, undo, native toolbar, original Orb move/resize, fixed display coordinates and original Retina pixels, crop clipping, input lock, scoped translation and Escape")
    }
}

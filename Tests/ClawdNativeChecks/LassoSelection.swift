import AppKit
import WebKit
@testable import Plaude

@main @MainActor struct LassoSelectionChecks {
    static func pages(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(pages) }
    static func json(_ web:WKWebView,_ script:String) async throws->[String:Any] {
        let raw = try await web.evaluateJavaScript("JSON.stringify((()=>{\(script)})())") as! String
        return try JSONSerialization.jsonObject(with:Data(raw.utf8)) as! [String:Any]
    }
    static func wait(_ body:() async throws->Bool) async throws {
        for _ in 0..<160 { if try await body() { return };try await Task.sleep(for:.milliseconds(25)) }
        preconditionFailure("Original lasso surface failed to become ready")
    }
    static func main() async throws {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        let folder=URL(fileURLWithPath:CommandLine.arguments[1]);try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let window=NSWindow(contentRect:NSRect(x:80,y:120,width:640,height:480),styleMask:[.titled],backing:.buffered,defer:false)
        let canvas=CaptureCanvas(frame:NSRect(x:0,y:0,width:640,height:480));window.contentView=canvas;window.orderBack(nil)
        let documents=pages(canvas);precondition(documents.count==2)
        let trail=documents[0],confirm=documents[1]
        print("Waiting for original lasso documents",trail.url?.path ?? "nil",confirm.url?.path ?? "nil");fflush(stdout)
        try await wait { (try? await trail.evaluateJavaScript("typeof window.plaudeLassoEmit==='function'")) as? Bool == true }
        try await wait { (try? await confirm.evaluateJavaScript("typeof window.plaudeLassoEmit==='function'")) as? Bool == true }
        print("Original lasso document bridge ready");fflush(stdout)
        let points=(0...60).map { i in CGPoint(x:280+150*cos(Double(i)*2*Double.pi/60),y:220+100*sin(Double(i)*2*Double.pi/60)) }
        canvas.begin(at:points[0]);for point in points.dropFirst().dropLast() { canvas.append(point) }
        try await wait { let state=try await json(trail,"const c=document.querySelector('canvas');const ctx=c.getContext('2d');const r=devicePixelRatio||1;return {pixel:[...ctx.getImageData(Math.round(430*r),Math.round(220*r),1,1).data],ball:getComputedStyle(document.querySelector('#cursor-ball')).display};"); return (state["pixel"] as? [Int])?.prefix(3).elementsEqual([217,119,87]) == true }
        print("Original trail renders Claude orange");fflush(stdout)
        let drawing=try await trail.takeSnapshot(configuration:nil);try NSBitmapImageRep(data:drawing.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("lasso-trail.png"))
        canvas.finish(at:points.last!);precondition(canvas.region != nil)
        try await wait { let state=try await json(confirm,"const s=document.querySelector('#selection');return {width:s.style.width,accent:getComputedStyle(document.documentElement).getPropertyValue('--accent').trim()};"); return state["width"] as? String == "300px" && state["accent"] as? String == "#d97757" }
        let state=try await json(confirm,"const s=document.querySelector('#selection');return {x:s.offsetLeft,y:s.offsetTop,width:s.offsetWidth,height:s.offsetHeight,handles:document.querySelectorAll('.handle').length,buttons:[...document.querySelectorAll('#bar button')].map(x=>x.textContent)};")
        precondition(state["handles"] as? Int == 4)
        print("Original confirmation frame and handles ready");fflush(stdout)
        var received:[String]=[],cancelled=false
        canvas.action={ action,rect in precondition(rect.width>=48 && rect.height>=48);received.append(action);canvas.result(ok:true,action:action) }
        canvas.cancel={ cancelled=true }
        _ = try await confirm.evaluateJavaScript("const h=document.querySelector('.handle-se');h.dispatchEvent(new PointerEvent('pointerdown',{button:0,pointerId:7,clientX:430,clientY:320,bubbles:true}));window.dispatchEvent(new PointerEvent('pointermove',{pointerId:7,clientX:470,clientY:350}));window.dispatchEvent(new PointerEvent('pointerup',{pointerId:7}));document.querySelector('#copy').click();true")
        try await wait { received==["copy"] }
        let adjusted=try await json(confirm,"const r=document.querySelector('#selection');return {width:r.offsetWidth,height:r.offsetHeight,copied:document.querySelector('#copy').classList.contains('done')};")
        precondition(adjusted["width"] as? Int == 340 && adjusted["height"] as? Int == 230 && adjusted["copied"] as? Bool == true)
        let image=try await confirm.takeSnapshot(configuration:nil);try NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent("lasso-confirm.png"))
        _ = try await confirm.evaluateJavaScript("document.querySelector('#send').click();true")
        canvas.end();canvas.reset();canvas.begin(at:points[0]);for point in points.dropFirst() { canvas.append(point) };canvas.finish(at:points.last!)
        precondition(pages(canvas)[0] === trail && pages(canvas)[1] === confirm)
        try await Task.sleep(for:.milliseconds(130));precondition(received==["copy"],"A previous capture timer sent a new capture")
        _ = try await confirm.evaluateJavaScript("window.webkit.messageHandlers.plaudeLasso.postMessage({nonce:'wrong',identity:'wrong',event:'action',payload:{action:'send',rect:{x:0,y:0,width:100,height:100}}});true")
        try await Task.sleep(for:.milliseconds(60));precondition(received==["copy"])
        _ = try await confirm.evaluateJavaScript("window.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}))")
        try await wait { cancelled }
        canvas.end();window.orderOut(nil)
        let report:[String:Any]=["originalTrailDocument":true,"originalConfirmDocument":true,"orange":"#d97757","closedRegion":state,"adjustedRegion":adjusted,"copyCallback":received,"wrongIdentityRejected":true,"reusedDocuments":true,"oldActionTimerRejected":true,"escapeCancels":true]
        try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("lasso-components.json"))
        print("Original lasso components, orange, adjustment, native action identity and Escape passed")
    }
}

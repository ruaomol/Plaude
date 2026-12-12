import AppKit
import SwiftUI
import WebKit
@testable import Plaude

@main struct ArtifactsInitialStateChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/claude-desktop-20261114")
   var windows=[NSWindow](), events=[String]()
   func wait()async {try! await Task.sleep(for:.milliseconds(35))}
   func web(_ view:NSView)->WKWebView? {(view as? WKWebView) ?? view.subviews.compactMap(web).first}
   for locale in ["zh-CN","en-US"] {
    let snapshot:[String:Any]=["scene":"artifacts","sessionID":"artifact-library","locale":locale,"files":[],"artifactKinds":[["id":"docs","title":locale=="zh-CN" ? "文档":"Docs","icon":"File"]]]
    let host=NSHostingView(rootView:CodePanelWebSurface(snapshot:snapshot,onAction:{action,_ in events.append(action)},desktopReference:true))
    let window=NSWindow(contentRect:.init(x:0,y:0,width:1000,height:740),styleMask:[.borderless],backing:.buffered,defer:false)
    window.isReleasedWhenClosed=false;window.contentView=host;window.orderOut(nil);windows.append(window)
    var surface:WKWebView?
    for _ in 0..<250 {if let w=web(host),(try? await w.evaluateJavaScript("!!document.querySelector('[data-cds=PageHeader]') && document.body.innerText.includes('"+(locale=="zh-CN" ? "创建你的第一个产物":"Create your first artifact")+"')")) as? Bool == true {surface=w;break};await wait()}
    guard let surface else {let details=try? await web(host)?.evaluateJavaScript("({text:document.body.innerText,errors:window.plaudeDesktopErrors})");fatalError("Initial empty gallery did not mount: " + String(describing:details))}
    let state=try! await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,search:document.querySelectorAll('input[type=search]').length,overflow:document.documentElement.scrollWidth>innerWidth+1,text:document.body.innerText,folder:!!document.querySelector('svg')})") as! [String:Any]
    precondition((state["errors"] as? [String])?.isEmpty == true && state["search"] as? Int == 0 && state["overflow"] as? Bool == false,"Initial state must have a collapsed search and no JS error: \(state)")
    precondition(!(state["text"] as! String).contains("Your artifacts will be listed"),"Generic fallback empty state replaced original first-artifact scene")
    if locale=="zh-CN" {
     let image=try! await surface.takeSnapshot(configuration:nil)
     if let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]) {try! png.write(to:folder.appendingPathComponent("artifacts-initial-fixed.png"))}
    }
    let searchLabel=locale=="zh-CN" ? "搜索产物":"Search artifacts"
    _=try! await surface.evaluateJavaScript("[...document.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')==='\(searchLabel)').click();void 0")
    for _ in 0..<100 {if (try? await surface.evaluateJavaScript("!!document.querySelector('input[type=search]')")) as? Bool == true {break};await wait()}
    _=try! await surface.evaluateJavaScript("(()=>{const i=document.querySelector('input[type=search]');Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set.call(i,'no such artifact');i.dispatchEvent(new Event('input',{bubbles:true}));i.dispatchEvent(new Event('change',{bubbles:true}));})()")
    await wait()
    _=try! await surface.evaluateJavaScript("document.querySelector('input[type=search]').dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));void 0")
    await wait()
    _=try! await surface.evaluateJavaScript("document.querySelector('[role=search] button').click();void 0")
    await wait()
    let visibleSearch=try! await surface.evaluateJavaScript("document.querySelectorAll('input[type=search]').length") as! Int
    precondition(visibleSearch == 0)
    let viewLabel=locale=="zh-CN" ? "列表":"List"
    _=try! await surface.evaluateJavaScript("[...document.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')==='\(viewLabel)').click();void 0")
    await wait()
    let errors=try! await surface.evaluateJavaScript("window.plaudeDesktopErrors") as! [String]
    precondition(errors.isEmpty,"Search clear invoked an undefined callback: \(errors)")
    let prompt=locale=="zh-CN" ? "有哪些事需要我关注":"What needs my attention"
    _=try! await surface.evaluateJavaScript("[...document.querySelectorAll('button')].find(b=>b.textContent.includes('\(prompt)')).click();void 0")
    for _ in 0..<100 {if events.contains("artifactPrompt") {break};await wait()}
    precondition(events.contains("artifactPrompt"),"Original starter chip did not reach native draft action")
   }
   precondition(!events.contains("error"),"Initial gallery raised a native rendering error")
   windows.forEach{$0.orderOut(nil)}
   print("PASS: original empty gallery on first mount in Chinese/English; collapsed search; clear/Escape callbacks; no runtime errors; native starter action")
   app.terminate(nil)
  };app.run()
 }
}

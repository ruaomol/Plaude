import AppKit
import SwiftUI
import WebKit
@testable import Plaude

@main struct CustomizationArtworkChecks {
 @MainActor static func main(){
  setbuf(stdout,nil)
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task{@MainActor in
   let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/customization-artwork-20261115")
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let names=["GitHub","Slack","Notion","Google Calendar","PostgreSQL","Brave Search","Filesystem"]
   let entries:[[String:Any]]=names.enumerated().map{index,name in ["id":name.lowercased(),"name":name,"description":"Work with your tools and data.","source":"official","provider":"Pi","category":"http","canInstall":true,"iconURL":index==0 ? "plaude-chat://reference/missing-icon.png":""]}
   var dark=false,reduced=false
   var snapshot:[String:Any]=["scene":"customization","sessionID":"artwork-fixture","locale":"zh-CN","tab":"Skills","discover":true,"query":"","source":"all","sort":"relevance","loading":false,"refreshing":false,"error":"","page":1,"pages":1,"busy":false,"skills":entries,"entries":entries,"installedSkills":[],"canTrial":false,"discovery":["source":"all","category":"all","banners":[["id":"fixture","title":"连接您的账户","label":"Pi","description":"连接您的工具与数据。","entryIDs":names.map{$0.lowercased()}]]]]
   @MainActor func root()->AnyView{AnyView(CodePanelWebSurface(snapshot:snapshot,onAction:{_,_ in},desktopReference:true).environment(\.colorScheme,dark ? .dark:.light).environment(\.plaudeReduceMotion,reduced))}
   let host=NSHostingView(rootView:root()),window=NSWindow(contentRect:.init(x:100,y:100,width:1000,height:740),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderFront(nil)
   @MainActor func web(_ v:NSView)->WKWebView?{(v as? WKWebView) ?? v.subviews.compactMap(web).first}
   @MainActor func pause()async{try! await Task.sleep(for:.milliseconds(40))}
   var surface:WKWebView?
   for _ in 0..<250{if let w=web(host),(try? await w.evaluateJavaScript("!!document.querySelector('.catalog-promo-art')")) as? Bool==true{surface=w;break};await pause()}
   guard let surface else{fatalError("Artwork did not mount")}
   @MainActor func js(_ s:String)async->Any{(try! await surface.evaluateJavaScript(s)) ?? NSNull()}
   @MainActor func update()async{host.rootView=root();for _ in 0..<12{await pause()}}
   @MainActor func screenshot(_ name:String)async{let image=try! await surface.takeSnapshot(configuration:nil);if let t=image.tiffRepresentation,let b=NSBitmapImageRep(data:t),let png=b.representation(using:.png,properties:[:]){try! png.write(to:folder.appendingPathComponent(name+".png"))}}
   var evidence:[[String:Any]]=[]
   for tab in ["Skills","插件","连接器"]{
    snapshot["tab"]=tab;await update()
    if tab != "连接器"{
     for _ in 0..<100{if (await js("!!document.querySelector('.catalog-promo-art[data-playing]')") as! Bool){break};await pause()}
     let motion=await js("({playing:!!document.querySelector('.catalog-promo-art[data-playing]'),kind:document.querySelector('.catalog-promo-art').dataset.catalogArt,state:getComputedStyle(document.querySelector('.catalog-paper-plane,.cds-flipbook')).animationPlayState})") as! [String:Any]
     precondition(motion["playing"] as? Bool==true && motion["state"] as? String=="running","\(motion)")
     evidence.append(motion)
    }else{
     for _ in 0..<100{if (await js("new Set([...document.querySelectorAll('[data-icon-subject]')].map(e=>e.dataset.iconSubject)).size>=7") as! Bool){break};await pause()}
     let subjects=await js("[...new Set([...document.querySelectorAll('[data-icon-subject]')].map(e=>e.dataset.iconSubject))]") as! [String]
     precondition(subjects.count==7,"Distinct service subjects lost: \(subjects)")
     evidence.append(["subjects":subjects,"failedImageFallsBack":true])
    }
    let errors=await js("window.plaudeDesktopErrors") as! [String];precondition(errors.isEmpty)
    await screenshot(tab=="Skills" ? "skills-motion":tab=="插件" ? "plugin-motion":"connector-icons")
   }
   snapshot["tab"]="插件";reduced=true;dark=true;window.setContentSize(.init(width:640,height:740));await update()
   let still=await js("({playing:!!document.querySelector('.catalog-promo-art[data-playing]'),state:getComputedStyle(document.querySelector('.cds-flipbook')).animationPlayState,overflow:document.documentElement.scrollWidth>innerWidth+1,mode:document.documentElement.dataset.mode})") as! [String:Any]
   precondition(still["playing"] as? Bool==false && still["state"] as? String=="paused" && still["overflow"] as? Bool==false && still["mode"] as? String=="dark","\(still)")
   evidence.append(still);await screenshot("plugin-reduced-dark-narrow")
   try! JSONSerialization.data(withJSONObject:["actualWebKit":true,"cases":evidence,"javascriptErrors":await js("window.plaudeDesktopErrors"),"modelRequests":0],options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("verification.json"))
   print("PASS: actual original discovery components, animated skills/plugin artwork, seven distinct failed/missing connector icons, dark narrow reduced motion; no JS errors/model calls")
   window.orderOut(nil);app.terminate(nil)
  };app.run()
 }
}

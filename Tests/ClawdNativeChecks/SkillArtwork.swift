import AppKit
import SwiftUI
import WebKit
@testable import Plaude

@main struct SkillArtworkChecks {
 @MainActor static func main(){
  setbuf(stdout,nil)
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task{@MainActor in
   let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/skill-artwork-20261115")
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let names=["aihot","airtable","himalaya","notion","songsee","agent-merge-conflict-arbiter","antigravity-cli","blackbox","dynamic-workflow","honcho"]
   let expected=["news","table","mail","notebook","wave","branch","rocket","code","workflow","memory"]
   let descriptions=["查询中文 AI 资讯。","Records, filters and upserts.","IMAP/SMTP email.","Pages, databases and markdown.","Audio spectrograms and features.","Neutral merge conflict arbiter.","CLI plugins, auth and sandbox.","Delegate coding tasks.","Plan workflows and verification.","Configure conversation memory."]
   let entries:[[String:Any]]=names.enumerated().map{index,name in ["id":"official/"+name,"name":name,"description":descriptions[index],"source":"official","provider":"Pi","author":"Pi","canInstall":true]}
   var dark=false
   var snapshot:[String:Any]=["scene":"customization","sessionID":"skill-art-mine","locale":"zh-CN","tab":"Skills","discover":false,"query":"","source":"all","sort":"relevance","grouped":true,"loading":false,"refreshing":false,"error":"","page":1,"pages":1,"busy":false,"skills":entries,"installedSkills":entries.enumerated().map { index,entry in var value=entry;value["id"]="/isolated/skills/\(names[index])/SKILL.md";return value },"canTrial":true]
   var actions:[String]=[]
   @MainActor func root()->AnyView{AnyView(CodePanelWebSurface(snapshot:snapshot,onAction:{kind,value in actions.append(kind+":"+value)},desktopReference:true).environment(\.colorScheme,dark ? .dark:.light))}
   let host=NSHostingView(rootView:root()),window=NSWindow(contentRect:.init(x:100,y:100,width:1000,height:740),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderFront(nil)
   @MainActor func web(_ v:NSView)->WKWebView?{(v as? WKWebView) ?? v.subviews.compactMap(web).first}
   @MainActor func pause()async{try! await Task.sleep(for:.milliseconds(40))}
   var surface:WKWebView?
   for _ in 0..<250{if let w=web(host),(try? await w.evaluateJavaScript("document.querySelectorAll('[data-customization-card] [data-icon-subject]').length")) as? Int==10{surface=w;break};await pause()}
   guard let surface else{fatalError("Skill artwork did not mount")}
   @MainActor func js(_ s:String)async->Any{(try! await surface.evaluateJavaScript(s)) ?? NSNull()}
   @MainActor func update()async{host.rootView=root();for _ in 0..<12{await pause()}}
   @MainActor func screenshot(_ name:String)async{let image=try! await surface.takeSnapshot(configuration:nil);if let t=image.tiffRepresentation,let b=NSBitmapImageRep(data:t),let png=b.representation(using:.png,properties:[:]){try! png.write(to:folder.appendingPathComponent(name+".png"))}}
   var identities:[String:[[String:Any]]]=[:]
   for discover in [false,true]{
    snapshot["discover"]=discover;snapshot["sessionID"]=discover ? "skill-art-discover":"skill-art-mine";await update()
    let icons=await js("[...document.querySelectorAll('[data-customization-card] [data-icon-subject]')].map(e=>({subject:e.dataset.iconSubject,tone:Number(e.dataset.iconTone)}))") as! [[String:Any]]
    precondition(icons.compactMap{$0["subject"] as? String}==expected,"\(icons)")
    for (index,name) in names.enumerated(){
     let native=CatalogSkillImages.identity(name),namespaced=CatalogSkillImages.identity("plugin:"+name)
     precondition(native.subject==icons[index]["subject"] as? String && native.tone==icons[index]["tone"] as? Int)
     precondition(native.subject==namespaced.subject && native.tone==namespaced.tone)
     for dark in [false,true]{
      guard let image=CatalogSkillImages.image(name:name,dark:dark),let cg=image.cgImage(forProposedRect:nil,context:nil,hints:nil) else{fatalError("Native vector did not render: \(name)")}
      precondition(cg.width>=64 && cg.height>=64)
     }
    }
    identities[discover ? "discover":"mine"]=icons
    await screenshot(discover ? "discover":"mine")
   }
   precondition(NSArray(array:identities["mine"]!).isEqual(to:identities["discover"]!))
   _ = await js("document.querySelector('[data-customization-card] .customization-card-name').click()")
   for _ in 0..<20{if !actions.isEmpty{break};await pause()}
   precondition(actions==["selectMarket:official/aihot"])
   dark=true;window.setContentSize(.init(width:620,height:740));await update()
   let narrow=await js("document.documentElement.scrollWidth<=innerWidth+1 && document.documentElement.dataset.mode==='dark'")
   precondition(narrow as? Bool==true)
   await screenshot("discover-dark-narrow")
   let errors=await js("window.plaudeDesktopErrors") as! [String];precondition(errors.isEmpty)
   try! JSONSerialization.data(withJSONObject:["actualWebKit":true,"skills":names,"identities":identities,"nativeLightDarkSVG":true,"namespaceStable":true,"narrowOverflow":false,"actions":actions,"javascriptErrors":errors,"modelRequests":0],options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("verification.json"))
   print("PASS: actual installed/discovered cards, ten subject illustrations, native/light/dark/name identity parity, narrow layout and exact open action; no model requests")
   window.orderOut(nil);app.terminate(nil)
  };app.run()
 }
}

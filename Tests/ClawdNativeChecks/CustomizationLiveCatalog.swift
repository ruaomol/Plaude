import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Production page + AppStore + real Pi read-only catalogue. Never installs
/// a skill, opens a conversation, sends a prompt or changes the user's defaults.
@main struct CustomizationLiveCatalogChecks {
 @MainActor static func main() {
  let app=NSApplication.shared; app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="customization-live-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   defaults.set(true,forKey:"independentRuntimeV1")
   let temporary=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:temporary,withIntermediateDirectories:true)
   defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temporary) }
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:temporary.appendingPathComponent("index.json"))
   store.setInterfaceLocale("zh-CN"); store.page = .customize
   let host=NSHostingView(rootView:CustomizationView(catalog:store.skillLibrary).environmentObject(store).environment(\.colorScheme,.light))
   let window=NSWindow(contentRect:.init(x:0,y:0,width:1000,height:740),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderFront(nil)
   @MainActor func web(_ view:NSView)->WKWebView? {(view as? WKWebView) ?? view.subviews.compactMap(web).first}
   @MainActor func pause()async {try! await Task.sleep(for:.milliseconds(100))}
   var surface:WKWebView?
   for _ in 0..<200 {
    if let w=web(host),(try? await w.evaluateJavaScript("!!document.querySelector('.customization-toolbar input[type=radio][value=shared]')")) as? Bool == true {surface=w;break}
    await pause()
   }
   guard let surface else {
    let failure = try? await web(host)?.evaluateJavaScript("({errors:window.plaudeDesktopErrors,controls:[...document.querySelectorAll('.customization-toolbar input,.customization-toolbar button,[role=radio]')].map(e=>({tag:e.tagName,type:e.type,value:e.value,label:e.getAttribute('aria-label'),text:e.textContent.trim()}))})")
    fatalError("Production customization scope failed to mount: \(String(describing:failure))")
   }
   let started=Date()
   _=try! await surface.evaluateJavaScript("document.querySelector('.customization-toolbar input[type=radio][value=shared]').click();void 0")
   for _ in 0..<400 {
    if !store.skillLibrary.marketplace.skills.isEmpty && !store.skillLibrary.marketplace.loading {break}
    await pause()
   }
   let market=store.skillLibrary.marketplace
   guard !market.skills.isEmpty else {fatalError("Real Pi catalogue unavailable: \(market.error ?? market.notice)")}
   let firstCardsMS=Date().timeIntervalSince(started)*1000
   // Let this read-only index refresh settle before shutting down its host.
   for _ in 0..<300 {if !market.refreshing {break};await pause()}
   let settledMS=Date().timeIntervalSince(started)*1000
   for _ in 0..<10 {await pause()}
   let observed=try! await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,text:document.body.innerText,cards:document.querySelectorAll('[data-customization-card]').length,rawTags:/<\\/?muted>/.test(document.body.innerText),discover:document.querySelector('[data-customization-root]').getAttribute('data-discover')})") as! [String:Any]
   precondition((observed["errors"] as? [String])?.isEmpty == true && observed["rawTags"] as? Bool == false && observed["discover"] as? String == "true")
   precondition((observed["cards"] as? Int ?? 0)>0 && market.hasCurrentResults)
   let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/Plaude-discovery")
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let image=try! await surface.takeSnapshot(configuration:nil)
   if let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]) {try! png.write(to:folder.appendingPathComponent("pi-discovery-live.png"))}
   for (index, kind, section) in [(1,"connector","connector-carousel"),(2,"plugin","plugin-promo")] {
    _ = try! await surface.evaluateJavaScript("document.querySelectorAll('.customization-tabs button')[\(index)].click();void 0")
    let state = store.customizationIntegrations
    for _ in 0..<400 {
     if state.kind == kind && state.hasCurrentResults && !state.refreshing && !state.loading {break}
     await pause()
    }
    for _ in 0..<4 { await pause() }
    let rendered = try! await surface.evaluateJavaScript("!!document.querySelector('[data-integration-kind=\(kind)] [data-customization-section=\(section)]') && document.querySelectorAll('.integration-native-card').length>0 && !window.plaudeDesktopErrors.length")
    precondition(rendered as? Bool == true && state.discover && state.kind == kind && !state.items.isEmpty,"Missing \(kind) \(state.error ?? "")")
    let screenshot = try! await surface.takeSnapshot(configuration:nil)
    if let tiff=screenshot.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]) {try! png.write(to:folder.appendingPathComponent("pi-"+kind+".png"))}
    print("PASS: \(kind) directory \(state.items.count) cards, \(section), refresh error \(state.error ?? "none")")
   }
   let result:[String:Any]=["passed":true,"scope":"Production CustomizationView + AppStore + DesktopBridge + native Pi catalogue; read-only discovery",
    "total":market.total,"visible":market.skills.count,"pages":market.pages,"refreshing":market.refreshing,"notice":market.notice,"error":market.error ?? "",
    "installs":0,"modelRequests":0,"firstCardsMS":firstCardsMS,"indexSettledMS":settledMS,"sourceCounts":Dictionary(grouping:market.skills,by:\.source).mapValues(\.count),"runtimeErrors":observed["errors"] ?? []]
   try! JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("live-catalog.json"))
   window.orderOut(nil);store.shutdown()
   print("PASS: production customization page and real Pi discovery; \(market.total) catalogue entries, \(market.skills.count) visible; native scope callback; no raw rich-text tags; no installation or model request")
   app.terminate(nil)
  };app.run()
 }
}

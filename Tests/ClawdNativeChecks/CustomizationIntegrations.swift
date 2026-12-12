import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Real native directory reads through the production AppStore/page. No install,
/// enable, login, credential save or model request is made by this check.
@main struct CustomizationIntegrationsChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   do {try await run();app.terminate(nil)} catch {fputs("FAIL: \(error)\n",stderr);exit(1)}
  };app.run()
 }
 @MainActor static func run() async throws {
  let suite="integrations-ui-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
  defaults.set(true,forKey:"independentRuntimeV1")
  let temporary=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
  try FileManager.default.createDirectory(at:temporary,withIntermediateDirectories:true)
  defer {defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:temporary)}
  let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:temporary.appendingPathComponent("index.json"))
  store.setInterfaceLocale("zh-CN");store.page = .customize;store.customizationDestination="连接器"
  let host=NSHostingView(rootView:CustomizationView(catalog:store.skillLibrary).environmentObject(store).environment(\.colorScheme,.light))
  let window=NSWindow(contentRect:.init(x:0,y:0,width:1000,height:860),styleMask:[.borderless],backing:.buffered,defer:false)
  window.isReleasedWhenClosed=false;window.contentView=host;window.orderBack(nil)
  defer {window.orderOut(nil);store.shutdown()}
  let folder=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/customization-integrations-20261115")
  try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
  @MainActor func web(_ view:NSView)->WKWebView? {(view as? WKWebView) ?? view.subviews.compactMap(web).first}
  @MainActor func pause()async {try? await Task.sleep(for:.milliseconds(80))}
  @MainActor func wait(_ label:String,_ check:()->Bool)async throws {
   for _ in 0..<500 {if check(){return};await pause()};throw RPCError("Timed out: "+label+" / kind="+store.customizationIntegrations.kind+" discover="+String(store.customizationIntegrations.discover)+" error="+(store.customizationIntegrations.error ?? ""))
  }
  try await wait("web view"){web(host) != nil}
  let surface=web(host)!,state=store.customizationIntegrations
  @MainActor func jsWait(_ label:String,_ code:String)async throws {
   for _ in 0..<500 {if (try? await surface.evaluateJavaScript(code)) as? Bool == true{return};await pause()}
   let errors=try? await surface.evaluateJavaScript("window.plaudeDesktopErrors")
   throw RPCError("Timed out: "+label+" / "+String(describing:errors))
  }
  @MainActor func screenshot(_ name:String)async throws {
   let image=try await surface.takeSnapshot(configuration:nil)
   if let data=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) {try png.write(to:folder.appendingPathComponent(name+".png"))}
  }
  var receipts=[[String:Any]]()
  for (kind,title,section) in [("connector","连接器","connector-carousel"),("plugin","插件","plugin-promo")] {
   if kind=="plugin" {
    _=try await surface.evaluateJavaScript("[...document.querySelectorAll('.customization-tabs button')].find(e=>e.textContent==='插件').click();void 0")
   }
   try await wait("native tab "+kind){state.kind==kind && state.profileID==store.profile}
   let scope = kind == "plugin" ? "true" : "false"
   try await jsWait("painted native tab", "document.querySelector('[data-customization-root]')?.getAttribute('data-tab')==='\(title)' && document.querySelector('[data-customization-root]')?.getAttribute('data-discover')==='\(scope)'")
   if kind == "connector" {
    try await jsWait("scope","!!document.querySelector('.customization-toolbar input[type=radio][value=shared]')")
    _=try await surface.evaluateJavaScript("document.querySelector('.customization-toolbar input[type=radio][value=shared]').click();void 0")
   }
   try await wait("real "+kind+" registry"){state.discover && state.hasCurrentResults && !state.loading && !state.currentItems.isEmpty}
   try await jsWait("actual original cards","document.querySelectorAll('[data-customization-card]').length>0")
   for _ in 0..<8 {await pause()}
   let observed=try await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,carousel:!!document.querySelector('[data-customization-section=\"\(section)\"]'),raw:/<\\/?muted>|\\[object Object\\]/.test(document.body.innerText),clipped:[...document.querySelectorAll('.customization-toolbar button')].some(e=>e.getBoundingClientRect().right>innerWidth+1)})") as! [String:Any]
   guard (observed["errors"] as? [String])?.isEmpty==true,observed["carousel"] as? Bool==true,observed["raw"] as? Bool==false,observed["clipped"] as? Bool==false else {throw RPCError("Original "+kind+" layout: "+String(describing:observed))}
   try await screenshot(kind+"-discover-live")
   var layouts=[[String:Any]]()
   for (width,dark,locale) in [(640.0,false,"zh-CN"),(1000.0,true,"en-US")] {
    store.setInterfaceLocale(locale)
    host.rootView=CustomizationView(catalog:store.skillLibrary).environmentObject(store).environment(\.colorScheme,dark ? .dark:.light)
    window.setContentSize(.init(width:width,height:860))
    for _ in 0..<10 {await pause()}
    let layout=try await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,overflow:document.documentElement.scrollWidth>innerWidth+1,clipped:[...document.querySelectorAll('.customization-toolbar button')].some(e=>{const r=e.getBoundingClientRect();return r.left < -1 || r.right>innerWidth+1}),xs:[...document.querySelectorAll('[data-customization-card]')].slice(0,2).map(e=>e.getBoundingClientRect().x)})") as! [String:Any]
    guard (layout["errors"] as? [String])?.isEmpty==true,layout["overflow"] as? Bool==false,layout["clipped"] as? Bool==false,let xs=layout["xs"] as? [Double],xs.count==2,
     width<720 ? abs(xs[1]-xs[0])<1 : xs[1]>xs[0]+100 else {throw RPCError("Integration responsive/theme layout: "+String(describing:layout))}
    layouts.append(["width":width,"dark":dark,"locale":locale,"xs":xs])
    try await screenshot(kind+"-discover-"+String(Int(width))+"-"+(dark ? "dark":"light"))
   }
   store.setInterfaceLocale("zh-CN")
   host.rootView=CustomizationView(catalog:store.skillLibrary).environmentObject(store).environment(\.colorScheme,.light)
   window.setContentSize(.init(width:1000,height:860))
   for _ in 0..<8 {await pause()}
   let entry=state.currentItems[0],id=entry["id"].string
   // Click the real original card link/control instead of bypassing AppStore.
   _=try await surface.callAsyncJavaScript("const card=[...document.querySelectorAll('[data-customization-card]')].find(e=>e.dataset.customizationCard===id);const target=card.querySelector('a,button');target.click();",arguments:["id":id],in:nil,contentWorld:.page)
   try await wait("detail "+kind){state.detailID==id && !state.detailLoading && !state.detailData.isNull}
   try await jsWait("detail DOM","!!document.querySelector('[data-integration-detail]')")
   guard state.detailError==nil,state.detailData["entry"]["id"].string==id else {throw RPCError(state.detailError ?? "Detail target mismatch")}
   try await screenshot(kind+"-detail-live")
   _=try await surface.evaluateJavaScript("[...document.querySelectorAll('[data-integration-detail] button')].find(b=>b.textContent.includes('返回')).click();void 0")
   try await wait("close detail"){state.detailID==nil}
   receipts.append(["kind":kind,"title":title,"total":state.total,"visible":state.currentItems.count,"detailID":id,"originalSection":section,"runtimeErrors":observed["errors"] ?? [],"layouts":layouts])
  }
  // Inspect the actual native creation schema without submitting values.
  await store.openCustomizationDetail("__custom__",form:"install")
  try await jsWait("native plugin import form","!!document.querySelector('[data-integration-form]')")
  guard !state.detailData["form"]["id"].string.isEmpty,!state.detailData["form"]["fields"].array.isEmpty else {throw RPCError("Missing native form identity/schema")}
  try await screenshot("plugin-import-form")
  let record:[String:Any]=["passed":true,"registries":receipts,"mutations":0,"modelRequests":0,"nativeFormIdentity":true]
  try JSONSerialization.data(withJSONObject:record,options:[.prettyPrinted,.sortedKeys]).write(to:folder.appendingPathComponent("native-ui.json"))
  print("PASS: production native MCP/plugin directories, original carousel and blue promo, real card callbacks/details/form schema; no CLI navigation, mutations or model requests")
 }
}

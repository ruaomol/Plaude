import AppKit
import SwiftUI
import WebKit
@testable import Plaude

/// Uses the production scheme handler, original component closure and scoped
/// bridge. The catalog is a fixture; no account, network or model is contacted.
@main struct CustomizationDiscoveryChecks {
 @MainActor static func main() {
  let app = NSApplication.shared; app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let evidence = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/customization-discovery-20261115")
   try! FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
   var events = [(String,String)]()
   let skills: [[String:Any]] = (0..<6).map { index in
    ["id":"official/fixture-\(index)","name":["data-analysis","document-reader","browser-research","web-development","spreadsheet-tools","code-review"][index],
     "description":"Read, explain and work with your local files using Pi skills.","source":"official","provider":"Pi","installed":index == 1]
   }
   var snapshot: [String:Any] = ["scene":"customization","sessionID":"fixture:Skills:true:one","locale":"zh-CN","tab":"Skills","discover":true,
    "query":"","source":"all","sort":"relevance","loading":false,"refreshing":false,"error":"","notice":"","page":1,"pages":3,"total":126,
    "busy":false,"actionID":"","trialID":"","trialError":"","canTrial":true,"skills":skills,"installedSkills":[],"entries":[],"grouped":true,"newest":false]
   @MainActor func root() -> AnyView {
    AnyView(CodePanelWebSurface(snapshot:snapshot,onAction:{events.append(($0,$1))},desktopReference:true)
     .environment(\.colorScheme, snapshot["dark"] as? Bool == true ? .dark : .light))
   }
   let host = NSHostingView(rootView: root())
   let window = NSWindow(contentRect:.init(x:0,y:0,width:1000,height:740),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed = false; window.contentView = host; window.orderOut(nil)
   @MainActor func web(_ view:NSView)->WKWebView? { (view as? WKWebView) ?? view.subviews.compactMap(web).first }
   @MainActor func pause() async { try! await Task.sleep(for:.milliseconds(35)) }
   var surface: WKWebView?
   for _ in 0..<250 {
    if let current = web(host), (try? await current.evaluateJavaScript("document.querySelectorAll('[data-customization-card]').length>=6")) as? Bool == true { surface = current; break }
    await pause()
   }
   guard let surface else {
    let failure = try? await web(host)?.evaluateJavaScript("({text:document.body.innerText,errors:window.plaudeDesktopErrors})")
    fatalError("Original discovery failed to mount: \(String(describing:failure))")
   }
   @MainActor func update() async {
    host.rootView = root()
    for _ in 0..<8 { await pause() }
   }
   @MainActor func state() async -> [String:Any] {
    try! await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,text:document.body.innerText,overflow:document.documentElement.scrollWidth>innerWidth+1,clippedControls:[...document.querySelectorAll('.customization-toolbar button')].filter(e=>{const r=e.getBoundingClientRect();return r.left < -1 || r.right > innerWidth+1}).map(e=>e.textContent),cards:[...document.querySelectorAll('[data-customization-card]')].map(e=>{const r=e.getBoundingClientRect();return {x:r.x,y:r.y,w:r.width,h:r.height}})})") as! [String:Any]
   }
   @MainActor func screenshot(_ name:String) async {
    let image = try! await surface.takeSnapshot(configuration:nil)
    if let data = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data:data), let png = bitmap.representation(using:.png,properties:[:]) { try! png.write(to:evidence.appendingPathComponent(name)) }
   }
   var measurements = [[String:Any]]()
   for (locale,width,dark) in [("zh-CN",1000.0,false),("en-US",1000.0,false),("zh-CN",640.0,false),("en-US",1000.0,true)] {
    snapshot["locale"] = locale; snapshot["dark"] = dark
    // Exercise the actual representable color environment.
    host.rootView = root()
    window.setContentSize(.init(width:width,height:740)); await update()
    let observed = await state()
    precondition((observed["errors"] as? [String])?.isEmpty == true && observed["overflow"] as? Bool == false,"Discovery runtime or width failure: \(observed)")
    let text = observed["text"] as! String
    precondition(!text.contains("<muted>") && (observed["clippedControls"] as? [String])?.isEmpty == true, "Toolbar leaked rich text or clipped controls: \(observed)")
    if locale == "zh-CN" {
     precondition(text.contains("我的") && text.contains("发现") && !text.contains("Show all") && !text.contains("Filter"), "Original scope or localization context was missing: \(text)")
    }
    let cards = observed["cards"] as! [[String:Any]]
    precondition(cards.count >= 6)
    if width == 1000 {
     let xs = cards.prefix(2).compactMap{$0["x"] as? Double}
     precondition(xs.count == 2 && xs[1] > xs[0] + 100,"Wide discovery did not retain two original horizontal cards")
    }
    measurements.append(["locale":locale,"width":width,"dark":dark,"cards":cards])
    await screenshot("discovery-\(locale)-\(Int(width))-\(dark ? "dark":"light").png")
   }
   snapshot["locale"] = "en-US"; window.setContentSize(.init(width:1000,height:740)); await update()
   let market = SkillMarketplaceState()
   market.kind = .extensionTool
   market.query = "pi-mcp-adapter"
   await market.load(profile: "inline-discovery-fixture")
   guard let verified = market.skills.first, verified.name == "pi-mcp-adapter" && verified.metadataOnly,
         verified.snapshotPackageURL?.host == "www.npmjs.com",
         market.hasCurrentResults else { preconditionFailure("The real packaged snapshot did not populate the existing marketplace") }
   let installed = await market.perform("install", skill: verified, profile: "inline-discovery-fixture") { _, _, _ in
       preconditionFailure("Read-only snapshot reached the install backend")
   }
   precondition(!installed)
   let original = snapshot["skills"] as! [[String: Any]]
   snapshot["skills"] = Array(original.prefix(1)) + [["id":"snapshot:fixture-offline", "name":"fixture-offline",
      "description":"Bundled metadata", "provider":"Pi", "source":"pi", "metadataOnly":true]] + Array(original.dropFirst())
   await update()
   let inlinePackage = try! await surface.evaluateJavaScript("""
       (() => {
          const row = document.querySelector('[data-customization-card="snapshot:fixture-offline"]');
          return !!row && row.closest('.customization-grid') !== null
             && !/Try|Add/.test(row.querySelector('.customization-card-actions').textContent)
             && ![...document.querySelectorAll('button')].some(b=>b.innerText.trim()==='Browse Pi Community');
       })()
       """)
   precondition(inlinePackage as? Bool == true, "Offline community data needs a standard read-only discovery card")
   await screenshot("discovery-inline-pi-community.png")
   _ = try! await surface.evaluateJavaScript("document.querySelector('[data-customization-card=\"snapshot:fixture-offline\"] .customization-card-name').click();void 0")
   for _ in 0..<60 { if events.contains(where:{$0.0 == "selectMarket" && $0.1 == "snapshot:fixture-offline"}) {break}; await pause() }
   precondition(events.contains(where:{$0.0 == "selectMarket" && $0.1 == "snapshot:fixture-offline"}))
   snapshot["skills"] = original; await update()

   _ = try! await surface.evaluateJavaScript("[...document.querySelectorAll('[data-customization-card] button')].find(b=>/Try|试用/.test(b.innerText)).click();void 0")
   for _ in 0..<60 { if events.contains(where:{$0.0 == "trySkill"}) {break}; await pause() }
   precondition(events.contains(where:{$0.0 == "trySkill" && $0.1.hasPrefix("official/fixture-")}),"Original Try did not emit the native catalog identifier")
   _ = try! await surface.evaluateJavaScript("(()=>{const search=[...document.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')==='Search');search.click();})()")
   for _ in 0..<40 { if (try? await surface.evaluateJavaScript("!!document.querySelector('.customization-search input')")) as? Bool == true {break}; await pause() }
   _ = try! await surface.evaluateJavaScript("(()=>{const input=document.querySelector('.customization-search input'),set=Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value').set;input.focus();for(const text of ['a','ab','abc']){set.call(input,text);input.dispatchEvent(new Event('input',{bubbles:true}));}})()")
   for _ in 0..<40 { if events.contains(where:{$0.0 == "query" && $0.1 == "abc"}) {break}; await pause() }
   let editingState = try! await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,inputs:[...document.querySelectorAll('.customization-search input')].map(e=>({value:e.value,type:e.type,html:e.outerHTML}))})")
   precondition(events.contains(where:{$0.0 == "query" && $0.1 == "abc"}),"Consecutive editing events were lost before the native acknowledgement: \(events) / \(editingState)")
   _ = try! await surface.evaluateJavaScript("window.plaudeWorkspaceUpdate=(original=>snapshot=>{window.__probeSnapshot=snapshot;return original(snapshot)})(window.plaudeWorkspaceUpdate);void 0")
   snapshot["refreshing"] = true; await update()
   let refreshingState = await state()
   precondition((refreshingState["cards"] as? [[String:Any]])?.count == skills.count,"Refreshing removed cached cards")
   _ = try! await surface.evaluateJavaScript("window.__oldSnapshot=window.__probeSnapshot;void 0")
   snapshot["sessionID"] = "fixture:Skills:true:two"; await update()
   let count = events.count
   _ = try! await surface.evaluateJavaScript("window.webkit.messageHandlers.workspace.postMessage({action:'install',value:'official/fixture-0',scene:'customization',sessionID:window.__oldSnapshot.sessionID,bridgeIdentity:window.__oldSnapshot.bridgeIdentity});window.webkit.messageHandlers.workspace.postMessage({action:'install',value:'official/fixture-0',scene:'customization',sessionID:window.__probeSnapshot.sessionID,bridgeIdentity:'invalid'});void 0")
   await pause(); precondition(events.count == count,"An old scope or forged bridge action reached the new catalog")
   snapshot["refreshing"] = false; snapshot["skills"] = []; snapshot["error"] = "Fixture offline catalog"; await update()
   let errorState = await state()
   precondition((errorState["text"] as? String)?.contains("Fixture offline catalog") == true,"A failed catalog became a silent empty page")
   snapshot["error"] = ""; snapshot["skills"] = skills; await update()
   precondition(!events.contains(where:{$0.0 == "error"}),"Original component raised native render errors")
   let log: [String:Any] = ["passed":true,"scope":"Original components in production WKWebView; fixture data only","measurements":measurements,"actions":events.map{["action":$0.0,"value":$0.1]}]
   try! JSONSerialization.data(withJSONObject:log,options:[.prettyPrinted,.sortedKeys]).write(to:evidence.appendingPathComponent("native-discovery.json"))
   window.orderOut(nil)
   print("PASS: original customization discovery in WebKit; two-column cards; Chinese/English; narrow width; native Try callback; visible cache during refresh; error recovery; stale scope and forged identity rejection")
   app.terminate(nil)
  }; app.run()
 }
}

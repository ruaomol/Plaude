import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct DesktopModsChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="ui-mod-check-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json"))
   store.profile=suite;store.mode = .code;store.sessionID="ui-mod-probe"
   let directory=DesktopUIMod.directory(profile:suite),folder=directory.appendingPathComponent("counter")
   defer {store.shutdown();defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:directory)}
   for name in [".claude-plugin","hooks"] {try! FileManager.default.createDirectory(at:folder.appendingPathComponent(name),withIntermediateDirectories:true)}
   try! Data("{\"name\":\"probe-counter\",\"displayName\":\"Counter\"}".utf8).write(to:folder.appendingPathComponent(".claude-plugin/plugin.json"))
   try! Data("{\"modules\":[\"./register.js\"]}".utf8).write(to:folder.appendingPathComponent("hooks/hooks.json"))
   let source="""
   export function register(on){let count=0;on('session.start',async($,e,next)=>{count=await $.store.get('count')||0;return next(e)});on('ui.render',{component:'AbovePrompt'},($,e)=>{const{Box,Text,Button}=$.ui.resolve(e);return Box({children:[Text({children:'Count '+count}),Button({key:'counter',label:'ModCounter',onPress:async()=>{await $.store.set('count',count+1);count++;await $.ui.invalidate('ui.render')}})]})})}
   """
   try! Data(source.utf8).write(to:folder.appendingPathComponent("hooks/register.js"))
   store.refreshDesktopMods();precondition(store.desktopUIMods.count==3)
   store.handleDesktopModAction("modToggle",value:"probe-counter",manager:true)
   let host=NSHostingView(rootView:DesktopModsView().environmentObject(store))
   let window=NSWindow(contentRect:.init(x:20,y:20,width:700,height:150),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderOut(nil)
   @MainActor func web(_ view:NSView)->WKWebView? {(view as? WKWebView) ?? view.subviews.compactMap(web).first}
   func wait()async {try! await Task.sleep(for:.milliseconds(30))}
   var surface:WKWebView?
   for _ in 0..<300 {if let view=web(host),(try? await view.evaluateJavaScript("document.body.innerText.includes('Count 0')")) as? Bool == true {surface=view;break};await wait()}
   guard let surface else {let details=try? await web(host)?.evaluateJavaScript("({errors:window.plaudeDesktopErrors,text:document.body.innerText})");fatalError("Worker-backed original Mod elements did not mount: "+String(describing:details))}
   _=try! await surface.evaluateJavaScript("document.querySelector('[data-held-key=counter]').click();void 0")
   for _ in 0..<200 {if store.desktopModStores["probe-counter"]?["count"] == .number(1),(try? await surface.evaluateJavaScript("document.body.innerText.includes('Count 1')")) as? Bool == true {break};await wait()}
   precondition(store.desktopModStores["probe-counter"]?["count"] == .number(1),"Mod did not await the real native store receipt")
   store.handleDesktopModAction("modToggle",value:"probe-counter",manager:true);await wait()
   store.handleDesktopModAction("modToggle",value:"probe-counter",manager:true)
   for _ in 0..<200 {if (try? await surface.evaluateJavaScript("document.body.innerText.includes('Count 1')")) as? Bool == true {break};await wait()}
   let restored=try! await surface.evaluateJavaScript("document.body.innerText.includes('Count 1')") as! Bool
   precondition(restored,"Native mod data did not survive worker replacement")
   let before=store.desktopModStores
   store.handleDesktopModAction("modStore",value:JSON.object(["requestID":.string("stale"),"modID":.string("probe-counter"),"revision":.string("old"),"key":.string("count"),"value":.number(9)]).pretty,manager:false)
   precondition(store.desktopModStores==before && !store.desktopModAcknowledgements.last!["error"].string.isEmpty)
   print("PASS: real WebKit Worker loads register(on), renders Claude 5.11492.5 Mod elements, routes button callback, awaits native persistent store, survives reload and rejects a stale source revision")
   window.orderOut(nil);app.terminate(nil)
  };app.run()
 }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct DesktopWorkspaceChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="desktop-workspace-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
   defaults.set(true,forKey:"independentRuntimeV1")
   let records=["code":SessionMetadata(mode:.code,cwd:folder.path,group:"Before"),"chat":SessionMetadata(mode:.chat,cwd:folder.path,group:"Before")]
   defaults.set(try! JSONEncoder().encode(records),forKey:"sessionMetadata")
   let index=folder.appendingPathComponent("index.json")
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index)
   store.mode = .code
   try! store.renameSessionSection("Before",to:"After")
   precondition(store.sessionRecords["code"]?.group == "After" && store.sessionRecords["chat"]?.group == "Before")
   store.removeSessionSection("After")
   let confirmation=store.confirmation!.id.uuidString
   let removed=await store.confirmAction(id:confirmation,value:"");precondition(removed)
   precondition(store.sessionRecords["code"]?.group == nil && store.sessionRecords["chat"] != nil)
   store.sessionID="code";store.draft="main draft";store.updateCodeSideChatDraft("side draft");store.shutdown()
   let restored=AppStore(starting:false,defaults:defaults,sessionIndexURL:index);restored.mode = .code;restored.sessionID="code"
   precondition(restored.codeSideChat.draft == "side draft" && restored.draft != "side draft")
   var prefs=CodeRailPreferences()
   precondition(!prefs.apply(.object(["kind":.string("open"),"scope":.string("other"),"section":.string("context"),"open":.bool(true)]),session:"code"))
   precondition(prefs.apply(.object(["kind":.string("open"),"scope":.string("code"),"section":.string("context"),"open":.bool(true)]),session:"code"))

   let source=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Fixtures/desktop-workspace.json")
   var snapshot=try! JSONSerialization.jsonObject(with:Data(contentsOf:source)) as! [String:Any]
   var actions:[String]=[]
   let host=NSHostingView(rootView:CodePanelWebSurface(snapshot:snapshot,onAction:{action,_ in actions.append(action)},desktopReference:true))
   let window=NSWindow(contentRect:.init(x:0,y:0,width:300,height:700),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderOut(nil)
   @MainActor func web(_ view:NSView)->WKWebView? {(view as? WKWebView) ?? view.subviews.compactMap(web).first}
   func wait()async {try! await Task.sleep(for:.milliseconds(30))}
   var surface:WKWebView?
   for _ in 0..<250 {if let view=web(host),(try? await view.evaluateJavaScript("document.querySelectorAll('[data-rail-card]').length >= 4")) as? Bool == true {surface=view;break};await wait()}
   guard let surface else {let details=try? await web(host)?.evaluateJavaScript("({errors:window.plaudeDesktopErrors,text:document.body.innerText})");fatalError("Latest original desktop rail did not mount in WebKit: " + String(describing:details))}
   let evidence=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/claude-desktop-20261114")
   try! FileManager.default.createDirectory(at:evidence,withIntermediateDirectories:true)
   func screenshot(_ name:String)async throws {let image=try await surface.takeSnapshot(configuration:nil);if let data=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) {try png.write(to:evidence.appendingPathComponent(name))}}
   try! await screenshot("native-session-rail.png")
   _=try! await surface.evaluateJavaScript("window.plaudeWorkspaceUpdate=(original=>snapshot=>{window.__probeSnapshot=snapshot;return original(snapshot)})(window.plaudeWorkspaceUpdate);void 0")
   snapshot["used"]=19000;host.rootView=CodePanelWebSurface(snapshot:snapshot,onAction:{action,_ in actions.append(action)},desktopReference:true)
   for _ in 0..<100 {if (try? await surface.evaluateJavaScript("!!window.__probeSnapshot")) as? Bool == true {break};await wait()}
   _=try! await surface.evaluateJavaScript("window.webkit.messageHandlers.workspace.postMessage({action:'folder',value:'',scene:'rail',sessionID:'desktop-qa',bridgeIdentity:'invalid'});void 0")
   await wait();precondition(actions.isEmpty,"Untrusted desktop action reached native code")
   _=try! await surface.evaluateJavaScript("window.__oldSnapshot=window.__probeSnapshot;document.querySelector('button[data-action=folder]').click();void 0")
   for _ in 0..<100 {if actions.contains("folder") {break};await wait()}
   precondition(actions == ["folder"],"Original control did not reach the scoped native adapter")
   snapshot["sessionID"]="next-session";host.rootView=CodePanelWebSurface(snapshot:snapshot,onAction:{action,_ in actions.append(action)},desktopReference:true)
   for _ in 0..<100 {if (try? await surface.evaluateJavaScript("window.__probeSnapshot.sessionID==='next-session'")) as? Bool == true {break};await wait()}
   _=try! await surface.evaluateJavaScript("window.webkit.messageHandlers.workspace.postMessage({action:'folder',value:'',scene:'rail',sessionID:window.__oldSnapshot.sessionID,bridgeIdentity:window.__oldSnapshot.bridgeIdentity});void 0")
   await wait();precondition(actions == ["folder"],"Old session action reached its replacement")
   snapshot=["scene":"artifacts","sessionID":"artifact-library","locale":"en-US","files":[
    ["id":"doc","title":"A real document","category":"docs","kind":"DOCX","size":"3 KB","updatedAt":Date().timeIntervalSince1970*1000,"icon":"File","typeSlug":"pages"],
    ["id":"slides","title":"A real deck","category":"slides","kind":"PPTX","size":"12 KB","updatedAt":Date().timeIntervalSince1970*1000,"icon":"Slides","typeSlug":"slides"]],
    "artifactKinds":[["id":"docs","title":"Docs","icon":"File"],["id":"slides","title":"Slides","icon":"Slides"]]]
   window.setContentSize(.init(width:1000,height:740))
   host.rootView=CodePanelWebSurface(snapshot:snapshot,onAction:{action,_ in actions.append(action)},desktopReference:true)
   var gallery=false
   for _ in 0..<200 {if (try? await surface.evaluateJavaScript("document.querySelectorAll('[data-gallery-card]').length===2")) as? Bool == true {gallery=true;break};await wait()}
   if !gallery {let details=try? await surface.evaluateJavaScript("({errors:window.plaudeDesktopErrors,text:document.body.innerText})");fatalError("Original Desktop gallery failed: " + String(describing:details))}
   _=try! await surface.evaluateJavaScript("document.querySelector('[data-gallery-card=doc] button[data-primary]').click();void 0")
   for _ in 0..<100 {if actions.contains("artifactOpen") {break};await wait()}
   precondition(actions.contains("artifactOpen"),"Original gallery card did not open its native file")
   try! await screenshot("native-artifact-gallery.png")
   _=try! await surface.evaluateJavaScript("[...document.querySelectorAll('button')].find(b=>b.textContent.includes('New artifact')||b.getAttribute('aria-label')==='New artifact').click();void 0")
   for _ in 0..<100 {if (try? await surface.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].some(e=>e.textContent.includes('Slides'))")) as? Bool == true {break};await wait()}
   _=try! await surface.evaluateJavaScript("[...document.querySelectorAll('[role=menuitem]')].find(e=>e.textContent.includes('Slides')).click();void 0")
   for _ in 0..<100 {if actions.contains("artifactCreate") {break};await wait()}
   precondition(actions.contains("artifactCreate"),"Original New artifact menu did not deliver the selected type")
   _=try! await surface.evaluateJavaScript("window.webkit.messageHandlers.workspace.postMessage({action:'loadError',bridgeIdentity:'invalid',value:'untrusted'});void 0")
   await wait();precondition(!actions.contains("error"))
   _=try! await surface.evaluateJavaScript("window.dispatchEvent(new ErrorEvent('error',{message:'Native initialization error receipt check'}));void 0")
   for _ in 0..<100 {if actions.contains("error") {break};await wait()}
   precondition(actions.contains("error"),"UI initialization errors were swallowed before native feedback")
   window.orderOut(nil);restored.shutdown()
   print("PASS: Claude 5.11492.5 rail and artifact gallery in WebKit, real scoped control callbacks, original New artifact menu, bridge identity and stale-session rejection, profile-owned side draft persistence, section rename isolation and removal preserving sessions")
   app.terminate(nil)
  }
  app.run()
 }
}

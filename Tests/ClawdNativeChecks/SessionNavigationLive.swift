import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// A disposable real gateway exercises navigation mutations without touching
/// any user conversation. One short prompt gives the session a catalog entry.
@main struct SessionNavigationLive {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let profile=CommandLine.arguments.dropFirst().first ?? ""
   precondition(profile.hasPrefix("plaude-style-qa-"))
   let suite="local.plaude.navigation-live."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-navigation-live-"+UUID().uuidString)
   let first=folder.appendingPathComponent("First"),second=folder.appendingPathComponent("Second")
   try! FileManager.default.createDirectory(at:first,withIntermediateDirectories:true);try! FileManager.default.createDirectory(at:second,withIntermediateDirectories:true)
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"));store.profile=profile
   let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
   let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(prefs))
   let window=NSWindow(contentRect:CGRect(x:40,y:40,width:1120,height:800),styleMask:[.titled,.closable],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.title="Plaude Live Navigation QA";window.contentView=host;window.makeKeyAndOrderFront(nil)
   @MainActor func webs(_ v:NSView)->[WKWebView] {(v as? WKWebView).map{[$0]} ?? v.subviews.flatMap(webs)}
   @MainActor func sidebar() async throws -> WKWebView {
    for _ in 0..<100 { for w in webs(host) where w.url?.lastPathComponent=="sidebar.html" {if (try? await w.evaluateJavaScript("!!document.querySelector('.sidebar-host')")) as? Bool == true {return w}};try await Task.sleep(for:.milliseconds(30)) };throw RPCError("Sidebar unavailable")
   }
   var report:[String:Any]=["passed":false,"realNativeStore":true,"realGateway":true,"realWebKitControls":true,"isolatedProfile":true]
   do {
    await store.connect();guard store.isConnected else {throw RPCError(store.error ?? "Connection failed")}
    store.newCodeConversation(in:first.path);store.draft="这是隔离的界面测试。只回复‘已就绪’，不调用工具。"
    await store.send()
    guard let id=store.sessionID,store.lastStopReason=="end_turn",!store.isRunning else {throw RPCError(store.error ?? "Real prompt failed")}
    report["model"]=store.modelName
    store.newCodeConversation(in:second.path)
    await store.openSession(store.navigationSession(id)!)
    let side=try await sidebar()
    for _ in 0..<100 {
     if (try? await side.evaluateJavaScript("document.querySelectorAll('.sidebar-project-group').length>=3")) as? Bool == true {break};try await Task.sleep(for:.milliseconds(30))
    }
    // The exact menu used by the user opens the native full-window CDS portal.
    _ = try await side.evaluateJavaScript("(()=>{const button=document.querySelector('.sidebar-project-sessions button[aria-haspopup=menu]');if(!button)throw Error('No real session row menu');button.click()})();void 0")
    try await Task.sleep(for:.milliseconds(250))
    var popup:WKWebView!
    for w in webs(host) where w !== side && w.url?.lastPathComponent=="sidebar.html" {if (try? await w.evaluateJavaScript("document.body.textContent.includes('移到项目')")) as? Bool == true {popup=w}}
    guard popup != nil else {throw RPCError("Real row portal did not open")}
    _ = try await popup.evaluateJavaScript("(()=>{const item=[...document.querySelectorAll('[role=menuitem]')].find(n=>n.textContent.includes('移到项目'));item.dispatchEvent(new MouseEvent('pointerover',{bubbles:true}));item.focus();item.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',code:'ArrowRight',bubbles:true}));})();void 0")
    try await Task.sleep(for:.milliseconds(350))
    _ = try await popup.evaluateJavaScript("(()=>{const item=[...document.querySelectorAll('[role^=menuitem]')].find(n=>n.textContent.trim()==='Second');if(!item)throw Error('Project submenu missing');item.click()})();void 0")
    for _ in 0..<300 {
     try await Task.sleep(for:.milliseconds(100))
     if store.error != nil && !store.libraryWorking {throw RPCError(store.error!)}
     if !store.libraryWorking,store.sessionRecords[id]?.cwd==SessionProjectPath.canonical(second.path) {break}
    }
    guard store.sessionRecords[id]?.cwd==SessionProjectPath.canonical(second.path) else {throw RPCError("UI project move was not acknowledged by owner")}
    let catalog=try await DesktopBridge.call("session_library",fields:["profile":.string(profile)])
    let stored=catalog["sessions"].array.first(where:{$0["id"].string==id})
    report["pathCheck"]=["expected":SessionProjectPath.canonical(second.path),"metadata":store.sessionRecords[id]?.cwd ?? "", "catalog":stored?["cwd"].string ?? "missing", "catalogCount":catalog["sessions"].array.count,"sessionID":id]
    guard stored?["cwd"].string==SessionProjectPath.canonical(second.path) else {throw RPCError("Catalog retained old project folder")}
    report["projectMoveThroughCDSMenu"]=true;report["backendCwdConfirmed"]=true
    let row=store.navigationSession(id)!
    try await store.renameSession(row,to:"Navigation integration verified")
    guard store.sessionRecords[id]?.backendTitle=="Navigation integration verified" else {throw RPCError("Rename not durable")}
    store.toggleSessionPin(store.navigationSession(id)!)
    for _ in 0..<200 {try await Task.sleep(for:.milliseconds(100));if store.sessionRecords[id]?.pinned==true {break}}
    guard store.sessionRecords[id]?.pinned==true else {throw RPCError(store.error ?? "Pin not durable")}
    report["renameAndPinConfirmed"]=true
    await store.removeWorkspaceSession(id)
    guard !store.workspaceSessions.contains(where:{$0.id==id}) else {throw RPCError("Tab removal failed")}
    for _ in 0..<3 {await store.refreshSessions();guard store.sessions.contains(where:{$0.id==id}) else {throw RPCError("Removing a tab deleted the conversation")}}
    await store.openSession(store.navigationSession(id)!)
    guard store.sessionID==id,store.sessionRecords[id]?.pinned==true,!store.transcript.items.isEmpty else {throw RPCError("Reopen did not retain real conversation")}
    report["tabRemovalKeepsConversationAndPin"]=true;report["reopenAndRepeatedRefresh"]=true;report["passed"]=true
   } catch {report["error"]=error.localizedDescription}
   store.client.stop();window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
   let data=try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]);print(String(decoding:data,as:UTF8.self));fflush(stdout);app.terminate(nil)
  };app.run()
 }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Disposable real Pi conversations. Never selects or submits a user history.
@main struct DesktopSplitLive {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="desktop-split-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   defaults.set(true,forKey:"independentRuntimeV1")
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
   let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
   let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(prefs))
   let window=NSWindow(contentRect:.init(x:50,y:50,width:1380,height:850),styleMask:[.titled,.closable],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.title="Plaude Split Integration Check";window.contentView=host;window.orderOut(nil)
   var result:[String:Any]=["passed":false,"realPi":true,"oneAppStore":true]
   func fixture(_ id:String)throws {
    let url=PiRuntime.root.appendingPathComponent("probe-session-ids.json")
    var ids=Set((try? JSONDecoder().decode([String].self,from:Data(contentsOf:url))) ?? []);ids.insert(id)
    try JSONEncoder().encode(ids.sorted()).write(to:url,options:.atomic)
   }
   @MainActor func webs(_ view:NSView)->[WKWebView] {(view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs)}
   do {
    await store.connect();guard store.isConnected else {throw RPCError(store.error ?? "Connect failed")}
    store.newCodeConversation(in:folder.path);store.draft="Isolated split view check. Do not call tools. Reply exactly FIRST_READY."
    await store.send();guard let first=store.sessionID,store.lastStopReason=="end_turn" else {throw RPCError(store.error ?? "First turn failed")};try fixture(first)
    store.draft="First pane preserved draft"
    let file=folder.appendingPathComponent("draft.txt");try "Attachment stays with the first pane".write(to:file,atomically:true,encoding:.utf8)
    store.attachments=[.init(url:file,block:.object(["type":.string("resource_link"),"uri":.string(file.absoluteString),"name":.string(file.lastPathComponent)]))]
    store.newCodeConversation(in:folder.path);store.draft="Isolated second conversation. Do not call tools. Reply exactly SECOND_READY."
    let secondTurn=Task { await store.send() }
    for _ in 0..<600 {if store.isRunning && store.sessionID != first {break};try await Task.sleep(for:.milliseconds(20))}
    guard let second=store.sessionID,second != first else {throw RPCError("Second conversation was not created")};try fixture(second)
    await store.openCodeSplit(first)
    guard store.codePaneSessionIDs == [second,first] else {throw RPCError(store.error ?? "The real sessions did not enter a split")}
    await store.focusCodePane(first)
    guard store.sessionID==first,store.draft=="First pane preserved draft",store.attachments.first?.url==file else {throw RPCError("Focus switched the draft or attachments to another owner")}
    await secondTurn.value
    let completed=store.codeConversationSnapshot(second)
    guard completed.transcript.items.contains(where:{$0.kind == .assistant && $0.text.contains("SECOND_READY")}),!completed.isRunning else {throw RPCError("Background reply did not settle in its own pane")}
    guard !store.transcript.items.contains(where:{$0.text.contains("SECOND_READY")}),store.draft=="First pane preserved draft" else {throw RPCError("Background session changed the focused pane")}
    var visible=0
    for _ in 0..<300 {
     visible=0
     for web in webs(host) where web.url?.lastPathComponent=="index.html" {
      if (try? await web.evaluateJavaScript("document.body.innerText.includes('FIRST_READY') || document.body.innerText.includes('SECOND_READY')")) as? Bool == true {visible += 1}
     }
     if visible>=2 {break};try await Task.sleep(for:.milliseconds(30))
    }
    guard visible>=2 else {throw RPCError("Two real transcript renderers did not mount")}
    store.closeCodePane(second)
    guard store.codePaneSessionIDs.isEmpty,store.sessionID==first,store.codeConversationSnapshot(second).transcript.items.contains(where:{$0.text.contains("SECOND_READY")}) else {throw RPCError("Closing a pane destroyed its conversation")}
    result["passed"]=true;result["draftAndAttachmentOwnership"]=true;result["backgroundStreamAndSettlement"]=true
    result["twoNativeWebKitTranscripts"]=true;result["closingPanePreservesHistory"]=true
    result["sessions"]=[first,second]
   } catch {result["error"]=error.localizedDescription}
   store.shutdown();window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
   print(String(decoding:try! JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self));fflush(stdout);app.terminate(nil)
  };app.run()
 }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct DesktopCollaborationLive {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="desktop-collaboration-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
   let folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   defaults.set(true,forKey:"independentRuntimeV1")
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
   let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
   let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(prefs))
   let window=NSWindow(contentRect:.init(x:40,y:40,width:1380,height:850),styleMask:[.titled,.closable],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.title="Plaude Collaboration Integration Check";window.contentView=host;window.orderOut(nil)
   var result:[String:Any]=["passed":false,"realPi":true],created=[String]()
   @MainActor func webs(_ view:NSView)->[WKWebView] {(view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs)}
   do {
    await store.connect();guard store.isConnected else {throw RPCError(store.error ?? "Connect failed")}
    store.newCodeConversation(in:folder.path)
    store.draft="/output-style End every response with STYLE_OK. This is an output preference; it does not change tool permissions."
    await store.send()
    store.draft="Isolated desktop integration check. Use work_sessions action=start exactly once, title Native child check, text Reply CHILD_READY and do not use tools or read files. Include all of that task in text. Necessary tool discovery is allowed. Do not do other work. After receiving the start receipt, reply WAITING and end this turn. When its attributed work_session_result arrives, acknowledge it without starting another session."
    await store.send();guard let parent=store.sessionID else {throw RPCError(store.error ?? "Parent was not created")};created.append(parent)
    result["selectedOutputStyleReachedModel"]=store.transcript.items.contains{$0.kind == .assistant && $0.text.contains("STYLE_OK")}
    var child:String?
    for _ in 0..<800 {
     if let row=store.workSessions.first(where:{$0["parentID"].string==parent}) {let id=row["sessionID"].string;if !id.isEmpty {child=id};if row["status"].string=="completed",row["reportStatus"].string=="terminal",!store.workSessionRunning(parent) {break}}
     try await Task.sleep(for:.milliseconds(200))
    }
    guard let child else {throw RPCError(store.error ?? "The actual model did not create a child")};created.append(child)
    guard store.sessionRecords[child]?.workParentID==parent else {throw RPCError("Native app did not adopt the full child session")}
    guard store.codeConversationSnapshot(child).transcript.items.contains(where:{$0.kind == .assistant && $0.text.contains("CHILD_READY")}) else {throw RPCError("Child history was not projected into its native owner")}
    guard !store.workSessionRunning(parent) else {throw RPCError("Native return admission did not settle")}
    var nested=false
    for _ in 0..<200 {for web in webs(host) {if (try? await web.evaluateJavaScript("!!document.querySelector('.desktop-code-child [data-session-id=\""+child+"\"]')")) as? Bool == true {nested=true}};if nested {break};try await Task.sleep(for:.milliseconds(30))}
    guard nested else {throw RPCError("Original sidebar did not display the interactive child")}
    await store.openCodeSplit(child);await store.focusCodePane(child)
    guard store.sessionID==child,store.codePaneSessionIDs.count==2 else {throw RPCError("Child could not be opened and continued in a real split")}
    let group="Native integration "+String(suite.suffix(8))
    let groups=JSON.array([.object(["name":.string(group),"session_ids":.array([.string(parent),.string(child)])])]).pretty
    store.draft="Continue this same work conversation. Use work_sessions action=organize with groups exactly \(groups). Necessary tool discovery is allowed. Do not create sessions or do other work. Report ORGANIZED only after the native receipt confirms success."
    await store.send()
    guard store.lastStopReason=="end_turn",store.sessionRecords[parent]?.group==group,store.sessionRecords[child]?.group==group else {throw RPCError(store.error ?? "Native section organization was not confirmed")}
    result["passed"]=true;result["nativeChildAdoptionAndHistory"]=true;result["originalNestedSidebar"]=true
    result["realChildContinuationInSplit"]=true;result["nativeSectionTransactionAndReceipt"]=true;result["sessions"]=created
   } catch {result["error"]=error.localizedDescription;result["nativeError"]=store.error ?? "";result["lastAssistant"]=String(store.transcript.items.last(where:{$0.kind == .assistant})?.text.suffix(1200) ?? "")}
   let fixtureURL=PiRuntime.root.appendingPathComponent("probe-session-ids.json")
   var fixtures=Set((try? JSONDecoder().decode([String].self,from:Data(contentsOf:fixtureURL))) ?? []);fixtures.formUnion(created)
   try? JSONEncoder().encode(fixtures.sorted()).write(to:fixtureURL,options:.atomic)
   store.shutdown();window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
   print(String(decoding:try! JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self));fflush(stdout);app.terminate(nil)
  };app.run()
 }
}

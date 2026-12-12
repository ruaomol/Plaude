import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct SessionNavigationChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="local.plaude.navigation."+UUID().uuidString,folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
   try! FileManager.default.createDirectory(at:folder.appendingPathComponent("project"),withIntermediateDirectories:true)
   try! FileManager.default.createDirectory(at:folder.appendingPathComponent("worktree"),withIntermediateDirectories:true)
   let defaults=UserDefaults(suiteName:suite)!,preferences=InterfacePreferences(defaults:defaults)
   defaults.set(true,forKey:"independentRuntimeV1");preferences.desktopClawdEnabled=false;preferences.motion="reduced"
   let project=SessionProjectPath.canonical(folder.appendingPathComponent("project").path),worktree=SessionProjectPath.canonical(folder.appendingPathComponent("worktree").path)
   var records:[String:SessionMetadata]=[:]
   for id in ["chat-a","chat-b","chat-c"] { records[id]=SessionMetadata(mode:.chat,cwd:PiRuntime.workspace.path,title:id) }
   records["code-a"]=SessionMetadata(mode:.code,cwd:project,title:"Code project")
   records["code-b"]=SessionMetadata(mode:.code,cwd:worktree,title:"Isolated task",originCwd:project)
   defaults.set(try! JSONEncoder().encode(records),forKey:"sessionMetadata")
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
   store.isConnected=true;store.sessions=records.map { .init(id:$0.key,title:$0.value.title!,cwd:$0.value.cwd,updatedAt:"") }
   for id in records.keys { store.registerWorkspaceSession(id) }
   store.sessionID="chat-a";store.sessionTitle="长对话定位测试"
   for i in 1...36 {
    store.transcript.user("第 \(i) 轮：" + ["先看看项目里的会话列表","这一段需要保留原有组件的质感","对话很长时仍然要能准确找到问题"][i % 3])
    store.transcript.items.append(.init(kind:.assistant,text:String(repeating:"这是第 \(i) 轮的实际回复，用来检查长对话定位与流式更新时的稳定性。\n\n",count:8)))
   }
   let first=store.currentSession!;store.draft="草稿 A";store.newConversation()
   store.sessionID="chat-b";store.sessionTitle="后台运行";store.transcript.user("background task");store.draft="草稿 B";store.isRunning=true;store.newConversation()
   await store.openSession(first)
   precondition(store.draft=="草稿 A" && store.navigationActivity("chat-b").running)
   store.reorderWorkspaceSession("chat-c",before:"chat-a")
   precondition(store.workspaceSessions.map(\.id).firstIndex(of:"chat-c")! < store.workspaceSessions.map(\.id).firstIndex(of:"chat-a")!)
   let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(preferences).environment(\.plaudeReduceMotion,true))
   let window=NSWindow(contentRect:CGRect(x:40,y:40,width:1180,height:820),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
   window.title="Plaude Navigation Regression";window.isReleasedWhenClosed=false;window.contentView=host;window.makeKeyAndOrderFront(nil)
   @MainActor func webs(_ v:NSView)->[WKWebView] { (v as? WKWebView).map{[$0]} ?? v.subviews.flatMap(webs) }
   @MainActor func web(_ file:String) async -> WKWebView {
    for _ in 0..<100 { if let w=webs(host).first(where:{$0.url?.lastPathComponent==file}), (try? await w.evaluateJavaScript("document.readyState==='complete' && !!document.querySelector('.turn-navigation-item')")) as? Bool == true { return w };try! await Task.sleep(for:.milliseconds(40)) }
    preconditionFailure("Transcript rail not mounted")
   }
   let transcript=await web("index.html")
   let count=try! await transcript.evaluateJavaScript("document.querySelectorAll('.turn-navigation-item').length") as! Int
   precondition(count==13,"Long histories should show at most 13 quiet marks")
   _ = try! await transcript.evaluateJavaScript("(()=>{document.querySelector('.transcript-scroll').focus();document.querySelector('.turn-navigation-item').dispatchEvent(new MouseEvent('mouseout',{bubbles:true,relatedTarget:document.body}));})();void 0")
   try! await Task.sleep(for:.milliseconds(80))
   let resting=try! await transcript.evaluateJavaScript("[...document.querySelectorAll('.turn-navigation-tick')].map(t=>t.style.width)") as! [String]
   precondition(resting.allSatisfy{$0=="4px"},"The rail should stay quiet until a turn is hovered: \(resting)")
   _ = try! await transcript.evaluateJavaScript("(()=>{const track=document.querySelector('.turn-navigation-track');for(let i=0;i<12;i++)track.dispatchEvent(new WheelEvent('wheel',{deltaY:-90,bubbles:true,cancelable:true}));})();void 0")
   try! await Task.sleep(for:.milliseconds(100))
   _ = try! await transcript.evaluateJavaScript("(()=>{const a=document.querySelectorAll('[data-turn-id]')[10],b=[...document.querySelectorAll('.turn-navigation-item')].find(b=>b.dataset.anchorId===a.dataset.turnId);if(!b)throw Error('Target turn missing from the rail window');b.dispatchEvent(new MouseEvent('mouseover',{bubbles:true}));b.click()})();void 0")
   try! await Task.sleep(for:.milliseconds(400))
   let position=try! await transcript.evaluateJavaScript("(()=>{const a=document.querySelectorAll('[data-turn-id]')[10],b=[...document.querySelectorAll('.turn-navigation-item')].find(b=>b.dataset.anchorId===a.dataset.turnId),s=document.querySelector('.transcript-scroll');return {offset:a.getBoundingClientRect().top-s.getBoundingClientRect().top,top:s.scrollTop,current:b?.getAttribute('aria-current')||'missing',visible:[...document.querySelectorAll('.turn-navigation-item')].map(b=>[...document.querySelectorAll('[data-turn-id]')].findIndex(a=>a.dataset.turnId===b.dataset.anchorId)),wrappers:[...s.firstElementChild.children].slice(0,15).map(r=>r.getBoundingClientRect().top),scrollWidth:s.scrollWidth,clientWidth:s.clientWidth}})()") as! [String:Any]
   precondition(abs((position["offset"] as! Double)-24)<2,"Jump landed at an estimated virtual row height: \(position)")
   precondition(position["current"] as? String=="step","Current marker disappeared: \(position)")
   precondition((position["scrollWidth"] as! Double)<=(position["clientWidth"] as! Double)+1,"Rail changed the transcript width")
   let savedTop=position["top"] as! Double
   store.transcript.items[store.transcript.items.count-1].text += String(repeating:"new streaming text\n\n",count:20)
   try! await Task.sleep(for:.milliseconds(400))
   let top=try! await transcript.evaluateJavaScript("document.querySelector('.transcript-scroll').scrollTop") as! Double
   precondition(abs(top-savedTop)<2,"Streaming pulled the reader away from the chosen turn")
   _ = try! await transcript.evaluateJavaScript("(()=>{const b=document.querySelectorAll('.turn-navigation-item')[10];b.dispatchEvent(new PointerEvent('pointerover',{pointerType:'mouse',bubbles:true}));b.focus()})();void 0")
   try! await Task.sleep(for:.milliseconds(300))
   let previewState=try! await transcript.evaluateJavaScript("(()=>{const card=document.querySelector('.turn-navigation-preview'),anchor=document.activeElement?.closest('.turn-navigation-item'),c=card?.getBoundingClientRect(),a=anchor?.getBoundingClientRect();return {count:document.querySelectorAll('[role=tooltip]').length,width:c?.width||0,height:c?.height||0,visible:card?getComputedStyle(card).opacity==='1':false,long:[...document.querySelectorAll('.turn-navigation-tick')].some(t=>t.style.width==='20px'),extraCounter:!!card?.querySelector('.turn-navigation-preview-count'),alignment:c&&a?Math.abs(c.top+c.height/2-a.top-a.height/2):999}})()") as! [String:Any]
   let tooltipCount=previewState["count"] as! Int
   precondition(tooltipCount==1,"Rail opened stacked preview cards")
   precondition(previewState["visible"] as? Bool == true && previewState["width"] as! Double > 200 && previewState["long"] as? Bool == true,"Claude preview card or hover expansion was not visible: \(previewState)")
   precondition(previewState["extraCounter"] as? Bool == false,"Turn preview should not repeat the turn index as a trailing count")
   precondition((previewState["alignment"] as! Double) < 1,"Turn preview did not stay aligned with its hovered marker: \(previewState)")
   let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
   try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/percho-turn-navigation-native.png"))
   // Same real renderer with full motion, a narrow viewport and dark tokens.
   preferences.motion="system";preferences.appearance="dark";window.setContentSize(CGSize(width:760,height:680))
   try! await Task.sleep(for:.milliseconds(350))
   _ = try! await transcript.evaluateJavaScript("(()=>{for(let i=0;i<4;i++)document.querySelector('.turn-navigation-track').dispatchEvent(new WheelEvent('wheel',{deltaY:90,bubbles:true,cancelable:true}));})();void 0")
   try! await Task.sleep(for:.milliseconds(100))
   _ = try! await transcript.evaluateJavaScript("(()=>{const a=document.querySelectorAll('[data-turn-id]')[18],b=[...document.querySelectorAll('.turn-navigation-item')].find(b=>b.dataset.anchorId===a.dataset.turnId);if(!b)throw Error('Wheel did not reveal later turns');b.click();b.focus()})();void 0")
   try! await Task.sleep(for:.milliseconds(650))
   let animated=try! await transcript.evaluateJavaScript("(()=>{const a=document.querySelectorAll('[data-turn-id]')[18],b=[...document.querySelectorAll('.turn-navigation-item')].find(b=>b.dataset.anchorId===a.dataset.turnId);return {offset:a.getBoundingClientRect().top-document.querySelector('.transcript-scroll').getBoundingClientRect().top,dark:document.documentElement.dataset.mode,reduced:document.documentElement.dataset.reducedMotion,overflow:document.documentElement.scrollWidth-innerWidth}})()") as! [String:Any]
   precondition(abs((animated["offset"] as! Double)-24)<2 && animated["dark"] as? String=="dark" && animated["overflow"] as! Int==0,"Animated narrow/dark jump failed: \(animated)")
   let narrowBitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:narrowBitmap)
   try! narrowBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/percho-turn-navigation-dark-narrow.png"))
   precondition(store.transcriptPositions["chat-a"]?["anchorID"] as? String != nil,"Reading position did not reach the native owner")
   preferences.appearance="system";preferences.motion="reduced";window.setContentSize(CGSize(width:1180,height:820))
   await store.removeWorkspaceSession("chat-b")
   precondition(!store.workspaceSessions.contains{$0.id=="chat-b"} && store.navigationActivity("chat-b").running,"Closing a background tab stopped its real task")
   await store.openSession(store.navigationSession("chat-b")!)
   precondition(store.draft=="草稿 B" && store.isRunning && store.workspaceSessions.contains{$0.id=="chat-b"})
   await store.removeWorkspaceSession("chat-b")
   precondition(store.sessionID != "chat-b" && store.navigationActivity("chat-b").running,"Closing active tab lost the parked task")
   store.newConversation(.code)
   precondition(store.workspaceSessions.count==2 && store.workspaceSessions.allSatisfy{store.sessionRecords[$0.id]?.mode == .code})
   precondition(store.navigationProjectPath(store.navigationSession("code-b")!)==project,"Worktree split away from its original project")
   precondition(store.sidebarSettings()["group"] as? String=="project")
   store.newCodeConversation(in:project)
   precondition(store.mode == .code && store.workspace==project && store.sessionID==nil)
   store.setNavigationGroup(project,expanded:false)
   precondition(store.navigationGroupExpansion[project]==false,"Last expanded group could not stay collapsed")
   try! await Task.sleep(for:.milliseconds(350))
   var sideText=""
   for w in webs(host) where w.url?.lastPathComponent=="sidebar.html" {
    if (try? await w.evaluateJavaScript("!!document.querySelector('.sidebar-host')")) as? Bool == true { sideText=try! await w.evaluateJavaScript("document.body.textContent") as! String }
   }
   precondition(sideText.contains("project") && sideText.contains("日常") && sideText.contains("chat-a"),"Code sidebar did not show everyday chats beside project sessions: \(sideText)")
   let codeBitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:codeBitmap)
   try! codeBitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/percho-code-projects-native.png"))
   for w in webs(host) where w.url?.lastPathComponent=="sidebar.html" { _ = try? await w.evaluateJavaScript("document.querySelector('[data-session-id=\\\"chat-a\\\"]').click();void 0") }
   try! await Task.sleep(for:.milliseconds(500))
   precondition(store.mode == .chat && store.sessionID == "chat-a","Selecting a daily conversation from Code did not open it in Chat mode")
   store.newConversation(.code);store.setNavigationGroup(project,expanded:true)
   store.setNavigationGroup(project,expanded:true)
   try! await Task.sleep(for:.milliseconds(200))
   var actualSidebar:WKWebView!
   for w in webs(host) where w.url?.lastPathComponent=="sidebar.html" { if (try? await w.evaluateJavaScript("!!document.querySelector('.sidebar-host')")) as? Bool == true { actualSidebar=w } }
   _ = try! await actualSidebar.evaluateJavaScript("[...document.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')==='Code project 更多选项').click();void 0")
   try! await Task.sleep(for:.milliseconds(300))
   var popupText=""
   for w in webs(host) where w !== actualSidebar && w.url?.lastPathComponent=="sidebar.html" { if let text=(try? await w.evaluateJavaScript("document.body.textContent")) as? String,text.contains("移到项目") {popupText=text} }
   precondition(popupText.contains("移到项目") && popupText.contains("从顶栏移出") && popupText.contains("重命名"),"Real CDS row menu did not include workspace editing operations: \(popupText)")
   store.referenceMenu=nil;store.nativeMenuDepth=0;store.setNavigationGroup(project,expanded:false)
   await store.openSession(first)
   let remounted=await web("index.html")
   try! await Task.sleep(for:.milliseconds(500))
   let restoredOffset=try! await remounted.evaluateJavaScript("(()=>{const a=document.querySelectorAll('[data-turn-id]')[18],b=[...document.querySelectorAll('.turn-navigation-item')].find(b=>b.dataset.anchorId===a.dataset.turnId);return a.getBoundingClientRect().top-document.querySelector('.transcript-scroll').getBoundingClientRect().top})()") as! Double
   precondition(abs(restoredOffset-24)<2,"Switching modes lost the selected turn after renderer remount: \(restoredOffset)")
   _ = try! await remounted.evaluateJavaScript("document.querySelector('.turn-navigation-item').dispatchEvent(new KeyboardEvent('keydown',{key:'End',bubbles:true}));void 0")
   try! await Task.sleep(for:.milliseconds(80))
   let lastReachable=try! await remounted.evaluateJavaScript("(()=>{const id=document.querySelectorAll('[data-turn-id]')[35].dataset.turnId;return [...document.querySelectorAll('.turn-navigation-item')].some(b=>b.dataset.anchorId===id)})()") as! Bool
   precondition(lastReachable,"Windowed rail hid the end of the conversation")
   store.setSidebarVisible(false)
   store.sidebarPreview=true
   precondition(SidebarPeekGeometry.isTurnRail(NSPoint(x:20,y:host.bounds.midY),in:host.bounds),"Collapsed sidebar's preview layer must yield the centered turn-rail hit area")
   precondition(!SidebarPeekGeometry.isTurnRail(NSPoint(x:100,y:host.bounds.midY),in:host.bounds),"Sidebar preview's expand control must remain outside the turn-rail hit area")
   store.sidebarPointer(insidePreview:true,overTurnRail:true)
   precondition(!store.sidebarPreview,"Moving onto the turn rail did not dismiss the collapsed sidebar overlay")
   try! await Task.sleep(for:.milliseconds(350))
   let foldedClick=try! await remounted.evaluateJavaScript("(()=>{const b=[...document.querySelectorAll('.turn-navigation-item')].pop(),r=b.getBoundingClientRect(),hit=document.elementFromPoint(r.left+r.width/2,r.top+r.height/2);b.click();return {hit:hit?.closest('.turn-navigation-item')===b,turn:b.dataset.anchorId}})()") as! [String:Any]
   precondition(foldedClick["hit"] as? Bool == true && foldedClick["turn"] as? String != nil,"The turn rail was obscured or not clickable with the sidebar folded: \(foldedClick)")
   _ = try! await remounted.evaluateJavaScript("(()=>{const b=[...document.querySelectorAll('.turn-navigation-item')].pop();b.dispatchEvent(new MouseEvent('mouseout',{bubbles:true,relatedTarget:document.body}));b.dispatchEvent(new MouseEvent('mouseover',{bubbles:true,relatedTarget:document.body}));})();void 0")
   try! await Task.sleep(for:.milliseconds(350))
   let foldedPreview=try! await remounted.evaluateJavaScript("(()=>{const r=document.querySelector('.turn-navigation-preview');return !!r&&getComputedStyle(r).opacity==='1'})()") as! Bool
   precondition(foldedPreview,"Hover preview disappeared when the sidebar was folded")
   store.newConversation(.code)
   let restored=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
   restored.mode = .code
   precondition(restored.workspaceSessions.map(\.id)==store.workspaceSessions.map(\.id),"Open tab order did not persist")
   precondition(restored.navigationGroupExpansion[project]==false)
   window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
   print("PASS: 36 real turn anchors; exact warmed jump; reading preserved during streaming; rail does not alter width; shared tab ordering; parked tasks survive tab close; per-session drafts; mode separation; worktree origin grouping; folder creation route; persisted empty expansion and workspace membership")
   app.terminate(nil)
  };app.run()
 }
}

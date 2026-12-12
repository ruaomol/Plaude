import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Read-only backend loads of histories created by the integration probes.
/// All displayed content, drafts, metadata and layout changes stay in this suite.
@main struct DesktopLayoutChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let evidence=URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/claude-desktop-20261114")
   func ids(_ name:String)throws->[String] {let text=try String(contentsOf:evidence.appendingPathComponent(name),encoding:.utf8);guard let start=text.range(of:"{") else {throw RPCError("Missing completed fixture result")};return (try JSONDecoder().decode(JSON.self,from:Data(text[start.lowerBound...].utf8)))["sessions"].array.map(\.string)}
   let suite="desktop-layout-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!,folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   var result:[String:Any]=["passed":false,"modelCalls":0,"backgroundWindow":true],window:NSWindow?,store:AppStore?
   do {
    let fixtureIDs=Array(Set(try ids("collaboration-live.log")+ids("split-live.log"))).sorted()
    let registered=Set(try JSONDecoder().decode([String].self,from:Data(contentsOf:PiRuntime.root.appendingPathComponent("probe-session-ids.json"))))
    guard fixtureIDs.count==4,Set(fixtureIDs).isSubset(of:registered) else {throw RPCError("Only registered disposable histories may be used")}
    let names=["阅读与布局验证","并行任务 · 输入与焦点","文档与表格预览","长标题：修复小窗口中的分屏与侧栏布局"]
    let records=Dictionary(uniqueKeysWithValues:fixtureIDs.enumerated().map{ index,id in (id,SessionMetadata(mode:.code,cwd:folder.path,title:names[index],group:"布局验证")) })
    defaults.set(try JSONEncoder().encode(records),forKey:"sessionMetadata");defaults.set(true,forKey:"independentRuntimeV1")
    let owner=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"));store=owner
    await owner.connect();guard owner.isConnected else {throw RPCError(owner.error ?? "Connect failed")}
    let rows=fixtureIDs.enumerated().map{index,id in SessionSummary(id:id,title:names[index],cwd:folder.path,updatedAt:"")}
    for (index,row) in rows.enumerated() {
     await owner.openSession(row)
     guard owner.sessionID==row.id,!owner.isLoading else {throw RPCError(owner.error ?? "Read-only fixture load failed")}
     owner.sessionTitle=names[index];owner.transcript=Transcript();owner.transcript.user("请检查分屏中的中文、长文字与代码布局。\n参考编号："+String(repeating:"layout1234567890",count:8))
     owner.transcript.apply(.object(["sessionUpdate":.string("agent_message_chunk"),"content":.object(["type":.string("text"),"text":.string("已确认每个会话保持独立的内容、草稿和焦点。\n\n- 内容可以正常换行与滚动。\n- 输入框和底部控件始终留在当前分屏内。\n\n```swift\nlet title = \"中文与长文本布局\"\n```\n\n| 项目 | 状态 |\n| --- | --- |\n| 输入与附件 | 保留 |\n| 非活动会话 | 清晰可读 |")])]))
     owner.transcript.endTurn();owner.draft="保留的草稿 \(index)"
    }
    await owner.openSession(rows[0]);await owner.openCodeSplit(rows[1].id)
    owner.sessions=rows+(0..<45).map{SessionSummary(id:"layout-list-\($0)",title:"较长会话标题与中文显示验证 \($0)",cwd:folder.path,updatedAt:"")}
    let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
    let host=NSHostingView(rootView:RootView().environmentObject(owner).environmentObject(prefs))
    let panel=NSWindow(contentRect:.init(x:0,y:0,width:1380,height:850),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);window=panel
    panel.isReleasedWhenClosed=false;panel.contentView=host;panel.orderOut(nil)
    @MainActor func descendants(_ view:NSView)->[NSView] {[view]+view.subviews.flatMap(descendants)}
    func wait(_ ms:Int=500)async {try! await Task.sleep(for:.milliseconds(ms))}
    var metrics=[[String:Any]]()
    @MainActor func verify(_ label:String,_ width:CGFloat,_ height:CGFloat,_ count:Int)async throws {
     panel.setContentSize(.init(width:width,height:height));host.layoutSubtreeIfNeeded();await wait(700)
     let webviews=descendants(host).compactMap{$0 as? WKWebView}.filter{$0.url?.lastPathComponent=="index.html" && $0.frame.width>20 && $0.frame.height>20}
     guard webviews.count==count else {throw RPCError("\(label): expected \(count) visible transcripts, got \(webviews.count)")}
     guard let editor=descendants(host).compactMap({$0 as? ComposerTextView}).first else {throw RPCError("\(label): native composer missing")}
     let editorFrame=editor.convert(editor.bounds,to:host)
     guard host.bounds.insetBy(dx:-1,dy:-1).contains(editorFrame),editorFrame.width>50 else {throw RPCError("\(label): composer escaped viewport: \(editorFrame)")}
     var panes=[[String:Any]]()
     var sidebarChecked=false
     for sidebar in descendants(host).compactMap({$0 as? WKWebView}) where sidebar.url?.lastPathComponent=="sidebar.html" {
      if (try? await sidebar.evaluateJavaScript("!!document.querySelector('.desktop-code-sidebar')")) as? Bool != true {continue}
      let layout=try await sidebar.evaluateJavaScript("(()=>{const f=document.querySelector('.desktop-code-footer'),n=document.querySelector('.dframe-nav-scroll'),icons=[...document.querySelectorAll('.desktop-code-nav [data-cds=Icon],.desktop-code-mode [data-cds=Icon],.workspace-mode [data-cds=Icon]')];return{footerBottom:f.getBoundingClientRect().bottom,height:innerHeight,overflow:document.documentElement.scrollWidth>innerWidth+1,scrollable:n.scrollHeight>n.clientHeight+20,icons:icons.length,glyphs:icons.every(e=>e.textContent.trim().length>0)}})()") as! [String:Any]
      guard abs((layout["footerBottom"] as! Double)-(layout["height"] as! Double))<2,layout["overflow"] as? Bool == false,layout["scrollable"] as? Bool == true,layout["glyphs"] as? Bool == true,(layout["icons"] as! Int)>=6 else {throw RPCError("\(label): sidebar footer, scrolling or original glyphs failed: \(layout)")}
      sidebarChecked=true
     }
     guard sidebarChecked else {throw RPCError("\(label): original sidebar missing")}
     for (index,web) in webviews.enumerated() {
      let frame=web.convert(web.bounds,to:host)
      guard host.bounds.insetBy(dx:-1,dy:-1).contains(frame) else {throw RPCError("\(label): pane escaped viewport: \(frame)")}
      let data=try await web.evaluateJavaScript("({width:innerWidth,overflow:document.documentElement.scrollWidth>innerWidth+1,scroll:!!document.querySelector('.transcript-scroll'),opacity:getComputedStyle(document.body).opacity})") as! [String:Any]
      guard data["overflow"] as? Bool == false,data["scroll"] as? Bool == true else {throw RPCError("\(label): transcript overflow")}
      panes.append(data)
      if label=="two-columns" {
       _=try await web.evaluateJavaScript("(()=>{const n=document.querySelector('.transcript-scroll');n.dispatchEvent(new WheelEvent('wheel',{deltaY:-1,bubbles:true}));n.scrollTop=0;n.dispatchEvent(new Event('scroll'));return true})()")
       await wait(80)
       let image=try await web.takeSnapshot(configuration:nil)
       if let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]) {try png.write(to:evidence.appendingPathComponent("fixed-split-pane-\(index).png"))}
      }
     }
     metrics.append(["layout":label,"width":width,"height":height,"panes":panes,"composerVisible":true,"sidebarFooterAndGlyphs":true])
    }
    try await verify("two-columns",1380,850,2)
    try await verify("vertical-split",820,760,2)
    try await verify("compact-tabs",620,380,1)
    panel.setContentSize(.init(width:1480,height:900));await wait()
    await owner.openCodeSplit(rows[2].id);await owner.openCodeSplit(rows[3].id)
    try await verify("four-grid",1480,900,4)
    try await verify("four-compact",620,540,1)
    guard owner.codePaneSessionIDs.count==4,owner.draft=="保留的草稿 0" else {throw RPCError("Responsive layout changed conversation ownership")}
    result["passed"]=true;result["metrics"]=metrics
   } catch {result["error"]=error.localizedDescription}
   store?.shutdown();window?.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
   print(String(decoding:try! JSONSerialization.data(withJSONObject:result,options:[.prettyPrinted,.sortedKeys]),as:UTF8.self));fflush(stdout);app.terminate(nil)
  };app.run()
 }
}

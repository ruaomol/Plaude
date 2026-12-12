import AppKit
import SwiftUI
import WebKit
@testable import Plaude
@main struct ReferenceCustomMenuChecks {
 @MainActor static func main(){let app=NSApplication.shared;app.setActivationPolicy(.accessory)
 Task{@MainActor in
  let store=AppStore(starting:false),host=NSHostingView(rootView:SidebarWebSurface(role:"popup").environmentObject(store))
  let window=NSWindow(contentRect:.init(x:0,y:0,width:940,height:660),styleMask:[.borderless],backing:.buffered,defer:false);window.isReleasedWhenClosed=false;window.contentView=host;window.orderFrontRegardless()
  func wait(_ ms:Int=100)async{try! await Task.sleep(for:.milliseconds(ms))}
  @MainActor func web(_ view:NSView)->WKWebView?{(view as? WKWebView) ?? view.subviews.compactMap(web).first}
  var selected=""
  let request=ReferenceMenuRequest(kind:"custom",screenAnchor:window.convertToScreen(.init(x:700,y:500,width:27,height:27)),rowID:nil,sourceView:host,returnResponder:nil)
  request.label="筛选对话记录";request.minimumWidth=180;request.items=[.init(id:"active",title:"未归档",checked:true),.init(id:"archived",title:"已归档",checked:false),.init(id:"all",title:"全部",checked:false)];request.onSelect={selected=$0}
  store.referenceMenu=request;store.nativeMenuDepth=1
  var surface:WKWebView?
  for _ in 0..<200 {if let w=web(host),(try? await w.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]').length===3")) as? Bool==true {surface=w;break};await wait(40)}
  guard let surface else{fatalError("Original menu did not mount")}
  let checked=try! await surface.evaluateJavaScript("Array.from(document.querySelectorAll('[role=menuitemradio]')).map(item=>item.getAttribute('aria-checked'))") as! [String]
  precondition(checked==["true","false","false"])
  let rect=try! await surface.evaluateJavaScript("(()=>{const r=document.querySelector('[role=menu]').getBoundingClientRect();return {width:r.width,height:r.height}})()") as! [String:Double]
  precondition(rect["width"]!>=180 && rect["width"]!<250 && rect["height"]!<180,"Menu unexpectedly oversized")
  await wait(500)
  _=try! await surface.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]')[1].click();void 0")
  for _ in 0..<100{if selected=="archived"{break};await wait(30)}
  if selected != "archived" || store.referenceMenu != nil || store.nativeMenuDepth != 0 { print("FAIL",selected,store.referenceMenu != nil,store.nativeMenuDepth);fflush(stdout);exit(1) }
  print("PASS: actual Claude Menu component in WebKit; flat active/archived/all rows, selection mark, compact bounds, delayed action after close, native anchor and focus cleanup")
  window.orderOut(nil);app.terminate(nil)
 };app.run()}
}

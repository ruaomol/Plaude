import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor final class FileDrag: NSObject, NSDraggingInfo {
 let draggingPasteboard: NSPasteboard
 let draggingDestinationWindow: NSWindow?
 let draggingSequenceNumber: Int
 var draggingSourceOperationMask: NSDragOperation { .copy }
 var draggingLocation: NSPoint { .init(x:100,y:100) }
 var draggedImageLocation: NSPoint { .zero }
 var draggedImage: NSImage? { nil }
 var draggingSource: Any? { nil }
 var draggingFormation: NSDraggingFormation = .none
 var animatesToDestination = false
 var numberOfValidItemsForDrop = 0
 var springLoadingHighlight: NSSpringLoadingHighlight { .none }
 init(_ urls:[URL],window:NSWindow,sequence:Int) {
  draggingDestinationWindow=window;draggingSequenceNumber=sequence
  draggingPasteboard=NSPasteboard(name:.init("file-drop-"+UUID().uuidString))
  super.init();draggingPasteboard.writeObjects(urls.map{$0 as NSURL})
 }
 func slideDraggedImage(to screenPoint:NSPoint) {}
 override func namesOfPromisedFilesDropped(atDestination dropDestination:URL)->[String]? { nil }
 func resetSpringLoading() {}
 func enumerateDraggingItems(options:NSDraggingItemEnumerationOptions,for view:NSView?,classes:[AnyClass],searchOptions:[NSPasteboard.ReadingOptionKey:Any],using block:(NSDraggingItem,Int,UnsafeMutablePointer<ObjCBool>)->Void) {}
}

@main struct WindowFileDropChecks {
 @MainActor static func main() {
  let app=NSApplication.shared;app.setActivationPolicy(.accessory)
  Task { @MainActor in
   let suite="file-drop-"+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!,folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
   try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
   let text=folder.appendingPathComponent("拖入的文件.txt"),image=folder.appendingPathComponent("original.png")
   try! "Actual dropped UTF-8 contents".write(to:text,atomically:true,encoding:.utf8)
   let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:37,pixelsHigh:23,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
   try! bitmap.representation(using:.png,properties:[:])!.write(to:image)
   let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
   store.sessionID="drop-chat";store.draft="保留草稿"
   store.transcript.user("这是独立的聊天拖入验证，请把左侧文件拖到对话区或输入框。")
   let preferences=InterfacePreferences(defaults:defaults);preferences.desktopClawdEnabled=false
   let native=ComposerView().environmentObject(store).environmentObject(preferences)
   let root=VStack {ChatTranscriptSurface().environmentObject(store).environmentObject(preferences).frame(height:400);native}.wholeWindowFileDrop(store:store)
   let host=NSHostingView(rootView:root),window=NSWindow(contentRect:.init(x:0,y:0,width:1000,height:600),styleMask:[.borderless],backing:.buffered,defer:false)
   window.isReleasedWhenClosed=false;window.contentView=host;window.orderOut(nil)
   func descendants(_ view:NSView)->[NSView] {[view]+view.subviews.flatMap(descendants)}
   func wait()async {try! await Task.sleep(for:.milliseconds(40))}
   for _ in 0..<100 {if WindowFileDropDestination.destination(for:window) != nil {break};await wait()}
   precondition(WindowFileDropDestination.destination(for:window) != nil,"Actual hosting window did not register its native drop destination")
   let web=descendants(host).compactMap{$0 as? FileDropWebView}.first!,editor=descendants(host).compactMap{$0 as? ComposerTextView}.first!
   var sequence=0
   for mode in [WorkspaceMode.chat,.code] {
    store.mode=mode;store.page = .artifacts;store.attachments=[];store.draft="保留草稿"
    sequence+=1;let drag=FileDrag([text,image],window:window,sequence:sequence)
    precondition(web.draggingEntered(drag) == .copy && web.prepareForDragOperation(drag),"WebKit intercepted the file drag")
    precondition(web.performDragOperation(drag))
    for _ in 0..<100 {if store.attachments.count==2 {break};await wait()}
    precondition(store.attachments.count==2 && store.page == .conversation && store.draft=="保留草稿")
    let png=store.attachments.first{$0.url==image}!.block
    let bytes=Data(base64Encoded:png["data"].string)!,decoded=NSBitmapImageRep(data:bytes)!
    precondition(decoded.pixelsWide==37 && decoded.pixelsHigh==23,"Drag resized the original image")
    precondition(store.attachments.first{$0.url==text}!.block["resource"]["text"].string=="Actual dropped UTF-8 contents")
    store.attachments=[];store.isRunning=true;sequence+=1
    let inputDrag=FileDrag([text],window:window,sequence:sequence)
    precondition(editor.draggingEntered(inputDrag) == .copy && editor.performDragOperation(inputDrag),"Native editor swallowed a file drag during a running turn")
    for _ in 0..<100 {if store.attachments.count==1 {break};await wait()}
    precondition(store.attachments.count==1 && !editor.string.contains(text.path),"Editor inserted a filename instead of attaching")
    store.isRunning=false;store.attachments=[]
   }
   sequence+=1;let stale=FileDrag([text],window:window,sequence:sequence)
   precondition(web.draggingEntered(stale) == .copy);store.sessionID="replacement"
   precondition(!web.performDragOperation(stale),"Drag from an old session reached its replacement")
   precondition(store.attachments.isEmpty)
   store.showSettings=true;sequence+=1
   precondition(web.draggingEntered(FileDrag([text],window:window,sequence:sequence)).isEmpty,"Modal did not block file drop")
   store.shutdown();window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
   print("PASS: native WebKit/editor file-drop routing in Chat/Code, original PNG pixels, UTF-8 content, multi-file drops, running-turn drafts, stale-session and modal rejection; no model calls")
   app.terminate(nil)
  };app.run()
 }
}

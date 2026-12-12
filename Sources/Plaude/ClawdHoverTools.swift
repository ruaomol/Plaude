import PiKit
import AppKit
import WebKit

/// Coopanion's actual hover component in a bounded, nonactivating child panel.
/// The WebView receives presentation only; native code validates each action.
@MainActor final class ClawdHoverTools: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKURLSchemeHandler {
    struct Action { let id:String;let title:String;let glyph:String;var on=false }
    private let panel:ClawdDesktopPanel
    private var web:WKWebView!
    private let url=URL(string:"plaude-chat://surface/pet-tools.html")!
    private let generation=UUID().uuidString
    private var ready=false,disposed=false,sending=false,enabled=false,shown=false
    private var snapshot:[String:Any]=[:]
    private var actionIDs=Set<String>()
    private weak var owner:NSWindow?
    private var lastFrame=CGRect.zero
    private var cursorPoint=CGPoint(x:-100000,y:-100000)
    var perform:((String)->Void)?
    var sound:((ClawdSoundCue)->Void)?
    private(set) var failure:String?
    var held:Bool { enabled && shown && panel.frame.insetBy(dx:6,dy:6).contains(cursorPoint) }
    var window:NSWindow { panel }
    var webView:WKWebView { web }
    private static let glyphs:[String:UInt32] = {
        let url=ReferenceAssets.url("native/Typography/anthropicons-glyphs.json")
        return (try? Data(contentsOf:url)).flatMap{try? JSONDecoder().decode([String:UInt32].self,from:$0)} ?? [:]
    }()
    static func glyph(_ name:String)->String {
        guard let code=glyphs[name],let scalar=UnicodeScalar(code) else { return "" }
        return String(scalar)
    }
    override init() {
        panel=ClawdDesktopPanel(contentRect:CGRect(x:0,y:0,width:48,height:82),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        super.init()
        let live=WKWebViewConfiguration();live.websiteDataStore = .nonPersistent();live.setURLSchemeHandler(self,forURLScheme:"plaude-chat")
        let content=WKWebView(frame:panel.contentView?.bounds ?? .zero,configuration:live)
        web=content
        content.setValue(false,forKey:"drawsBackground");content.autoresizingMask=[.width,.height];content.navigationDelegate=self
        content.configuration.userContentController.add(self,name:"petTools")
        panel.contentView=content;panel.identifier=NSUserInterfaceItemIdentifier("PlaudePetTools")
        panel.isOpaque=false;panel.backgroundColor = .clear;panel.hasShadow=false;panel.isReleasedWhenClosed=false;panel.hidesOnDeactivate=false
        panel.isMovable=false;panel.animationBehavior = .none;panel.isExcludedFromWindowsMenu=true
        panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.ignoresCycle];panel.ignoresMouseEvents=true
        content.load(URLRequest(url:url))
    }
    private var content:WKWebView { panel.contentView as! WKWebView }
    func update(body:CGRect,screen:CGRect,owner:NSWindow,cursor:CGPoint,enabled:Bool,dark:Bool,reduced:Bool,skin:ClawdProviderSkin = .plaude,actions:[Action]) {
        guard !disposed else { return }
        self.enabled=enabled;self.owner=owner;actionIDs=Set(actions.map(\.id))
        cursorPoint=cursor
        let targetAppearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        if panel.appearance?.name != targetAppearance?.name { panel.appearance = targetAppearance }
        let rows=min(3,max(1,actions.count)),columns=max(1,(actions.count+2)/3)
        let size=CGSize(width:CGFloat(columns)*28+CGFloat(columns-1)*6+20,height:CGFloat(rows)*28+CGFloat(rows-1)*6+20)
        let right=body.maxX+10
        let onLeft=right+size.width>screen.maxX-8
        let target=CGRect(x:min(max(screen.minX+8,onLeft ? body.minX-10-size.width:right),screen.maxX-size.width-8),y:min(max(screen.minY+8,body.midY-size.height/2),screen.maxY-size.height-8),width:size.width,height:size.height)
        // Just like upstream follow(): an action stays under the pointer while
        // the character or its size moves. Rejoin after the pointer leaves.
        if !held || lastFrame == .zero { panel.setFrame(target,display:false);lastFrame=target }
        if enabled,owner.isVisible {
            if panel.parent !== owner { panel.parent?.removeChildWindow(panel);panel.level=owner.level;owner.addChildWindow(panel,ordered:.above) }
            panel.orderFrontRegardless()
        } else { hide();return }
        let frame=panel.frame
        snapshot=["generation":generation,"time":ProcessInfo.processInfo.systemUptime,"enabled":enabled,"dark":dark,"skin":skin.rawValue,"reducedMotion":reduced,"leftSide":onLeft,
                  "cursor":["x":cursor.x-frame.minX,"y":frame.maxY-cursor.y],
                  "body":["left":body.minX-frame.minX,"right":body.maxX-frame.minX,"top":frame.maxY-body.maxY,"bottom":frame.maxY-body.minY],
                  "actions":actions.map{["id":$0.id,"title":$0.title,"glyph":$0.glyph,"on":$0.on] as [String:Any]}]
        publish()
    }
    private func publish() {
        guard ready,!disposed,!sending,!snapshot.isEmpty else { return };sending=true
        let value=snapshot
        Task { @MainActor [weak self] in
            guard let self else { return }
            do { _=try await content.callAsyncJavaScript("window.plaudePetToolsUpdate(snapshot)",arguments:["snapshot":value],in:nil,contentWorld:.page);failure=nil }
            catch { failure=error.localizedDescription }
            sending=false
        }
    }
    func hide() {
        if panel.isVisible,ready { content.evaluateJavaScript("window.plaudePetToolsSuspend?.()",completionHandler:nil) }
        enabled=false;shown=false;panel.ignoresMouseEvents=true
        if panel.isVisible { panel.orderOut(nil) }
    }
    func stop() { guard !disposed else { return };disposed=true;hide();content.stopLoading();content.navigationDelegate=nil;content.configuration.userContentController.removeScriptMessageHandler(forName:"petTools");perform=nil;sound=nil;panel.parent?.removeChildWindow(panel) }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
        guard !disposed,message.frameInfo.isMainFrame,message.frameInfo.request.url == url,let value=message.body as? [String:Any],let action=value["action"] as? String else { return }
        if action == "ready" { ready=true;publish();return }
        guard enabled,value["generation"] as? String == generation,let id=value["value"] as? String else { return }
        if action == "visibility" { shown=id == "shown";panel.ignoresMouseEvents = !shown;return }
        if action == "sound",id == "tick" { sound?(.tick);return }
        if action == "action",shown,panel.isVisible,owner?.isVisible == true,actionIDs.contains(id) { sound?(.select);perform?(id) }
    }
    func webView(_ webView:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) { decisionHandler(action.request.url == url ? .allow:.cancel) }
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask) {
        guard let request=task.request.url,request.scheme == "plaude-chat" else { task.didFailWithError(URLError(.unsupportedURL));return }
        let root=PlaudeEdition.resourceRoot
        let file:URL,mime:String
        if request.host == "reference",request.path == "/anthropicons-variable.woff2" { file=ReferenceAssets.url("native/Typography/anthropicons-variable.woff2");mime="font/woff2" }
        else if request.host == "surface",["/pet-tools.html","/pet-tools.js","/pet-tools.css"].contains(request.path) {
            let directory=Bundle.main.resourceURL?.appendingPathComponent("ChatSurface") ?? root.appendingPathComponent(".build/ChatSurface")
            file=directory.appendingPathComponent(String(request.path.dropFirst()));mime=request.path.hasSuffix("html") ? "text/html":request.path.hasSuffix("js") ? "text/javascript":"text/css"
        } else { task.didFailWithError(URLError(.noPermissionsToReadFile));return }
        guard let data=try? Data(contentsOf:file),data.count<=2*1024*1024 else { task.didFailWithError(URLError(.fileDoesNotExist));return }
        task.didReceive(URLResponse(url:request,mimeType:mime,expectedContentLength:data.count,textEncodingName:mime.hasPrefix("text/") ? "utf-8":nil));task.didReceive(data);task.didFinish()
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask) {}
}

import AppKit
import WebKit

// Exercise the actual production bundle, CSS, custom scheme and lazy grammar
// modules in WKWebView. This does not read or mutate the user's conversations.
@MainActor final class Harness: NSObject, WKScriptMessageHandler, WKURLSchemeHandler {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let reference = URL(fileURLWithPath:FileManager.default.currentDirectoryPath).appendingPathComponent(".build/ChatReference")
    var view: WKWebView!
    var window: NSWindow!
    var errors = [String]()
    var requests = Set<String>()
    var actions = [[String:Any]]()
    var started = false
    var metrics = [String:Any]()
    func start() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(self, forURLScheme:"plaude-chat")
        configuration.userContentController.add(self,name:"chat")
        configuration.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('error',e=>window.webkit.messageHandlers.chat.postMessage({action:'qaError',value:e.error?.stack||e.message}));window.addEventListener('unhandledrejection',e=>window.webkit.messageHandlers.chat.postMessage({action:'qaError',value:String(e.reason)}));",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        view = WKWebView(frame:NSRect(x:0,y:0,width:980,height:1100),configuration:configuration)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "Plaude Code Renderer Parity"
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        view.load(URLRequest(url:URL(string:"plaude-chat://surface/index.html")!))
        DispatchQueue.main.asyncAfter(deadline:.now()+45){if !self.started { self.finish(error:"No renderer ready bridge") }}
    }
    func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage){
        guard let data=message.body as? [String:Any],let action=data["action"] as? String else{return}
        if action=="qaError" { errors.append(data["value"] as? String ?? "unknown") }
        else if action=="ready",!started {started=true;Task{do{try await self.check()}catch{self.finish(error:String(describing:error))}}}
        else { actions.append(data) }
    }
    func js(_ source:String) async throws -> Any? { try await view.evaluateJavaScript(source) }
    func settle(_ milliseconds:UInt64=300) async {try? await Task.sleep(nanoseconds:milliseconds*1_000_000)}
    func snapshot(_ name:String) async throws {
        let image=try await view.takeSnapshot(configuration:nil)
        guard let data=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:data),let png=bitmap.representation(using:.png,properties:[:]) else{return}
        try png.write(to:root.appendingPathComponent("Artifacts/rea/code-parity-20261023/"+name+".png"))
    }
    func check() async throws {
        let fixture=try String(contentsOf:root.appendingPathComponent("Tests/Fixtures/code-renderer-parity.json"),encoding:.utf8)
        _ = try await js("window.qaFixture=\(fixture);window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(800)
        let script=try String(contentsOf:root.appendingPathComponent("Tests/CodeRendererChecks/checks.js"),encoding:.utf8)
        metrics["checks"]=try await view.callAsyncJavaScript(script,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("code-light-verified")
        guard actions.contains(where:{$0["action"] as? String == "link" && ($0["value"] as? String)?.contains("example.com")==true}) else {finish(error:"Code link bridge failed");return}
        guard actions.contains(where:{$0["action"] as? String == "file" && $0["value"] as? String == "file-source"}) else {finish(error:"Code file bridge failed");return}
        _ = try await js("window.qaFixture.dark=true;window.qaFixture.reducedMotion=true;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        window.setContentSize(NSSize(width:460,height:900));await settle(500)
        metrics["darkNarrow"]=try await js("JSON.stringify({width:innerWidth,documentWidth:document.documentElement.scrollWidth,mode:document.documentElement.dataset.mode,headerFill:getComputedStyle(document.querySelector('th')).backgroundColor})")
        _ = try await js("if(document.documentElement.scrollWidth>innerWidth+1)throw Error('Narrow Code transcript overflows');document.querySelector('.transcript-scroll').scrollTop=0;void 0")
        await settle(100);try await snapshot("code-dark-narrow-verified")
        metrics["wideTable"] = try await view.callAsyncJavaScript("""
        window.qaFixture.items.push({id:'wide-user',kind:'user',text:'宽表格与任务卡片'},{id:'tasks',kind:'tool',widget:{type:'tasks',items:[{content:'第一项',status:'completed'},{content:'第二项',status:'in_progress'}]}},{id:'wide-table',kind:'assistant',text:'| A | B | C | D | E | F | G | H |\\n| --- | --- | --- | --- | --- | --- | --- | --- |\\n| 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |'});
        window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        await new Promise(resolve=>setTimeout(resolve,400));
        const turn=document.querySelector('[data-turn-id=wide-user]'),expand=turn.querySelector('.code-table-expand');
        if(!expand)throw Error('Wide table has no expansion control');
        if(turn.querySelectorAll('[data-cds=TurnStatusStep]').length!==2)throw Error('Code task card did not use original steps');
        expand.click();await new Promise(resolve=>setTimeout(resolve,300));
        const dialog=document.querySelector('[role=dialog]');
        if(!dialog?.querySelector('table')||dialog.querySelectorAll('th').length!==8)throw Error('Expanded table lost its columns');
        return JSON.stringify({columns:dialog.querySelectorAll('th').length,dialog:true,tasks:2});
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("code-expanded-table")
        metrics["bridgeActions"]=actions.filter{["file","link"].contains($0["action"] as? String ?? "")}
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "code-parity-20261023/webkit-validation.json"
        if let data=try? JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:root.appendingPathComponent("Artifacts/rea/"+report))}
        print("Renderer checks: \(errors.isEmpty ? "completed" : "FAILED") \(errors)")
        exit(errors.isEmpty ? 0 : 1)
    }
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask){
        guard let url=task.request.url else{return}
        let base=url.host=="surface" ? root.appendingPathComponent(".build/ChatSurface") : reference
        let file=base.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(base.path+"/"),let data=try? Data(contentsOf:file) else{ errors.append("Resource missing: "+url.absoluteString);task.didFailWithError(URLError(.fileDoesNotExist));return }
        if ["js","mjs"].contains(file.pathExtension),url.host=="reference" {requests.insert(file.lastPathComponent)}
        let mime=["html":"text/html","js":"text/javascript","mjs":"text/javascript","css":"text/css","woff2":"font/woff2","woff":"font/woff","png":"image/png","svg":"image/svg+xml"][file.pathExtension] ?? "application/octet-stream"
        let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":mime,"Access-Control-Allow-Origin":"*"])!
        task.didReceive(response);task.didReceive(data);task.didFinish()
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask){}
}
let app=NSApplication.shared
app.setActivationPolicy(.accessory)
MainActor.assumeIsolated {
    let harness=Harness()
    harness.start()
    app.run()
}

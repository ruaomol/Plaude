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
        configuration.userContentController.add(self,name:"sidebar")
        configuration.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('error',e=>window.webkit.messageHandlers.sidebar.postMessage({action:'qaError',value:e.message}));window.addEventListener('unhandledrejection',e=>window.webkit.messageHandlers.sidebar.postMessage({action:'qaError',value:String(e.reason)}));",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        view = WKWebView(frame:NSRect(x:0,y:0,width:328,height:700),configuration:configuration)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "Plaude Renderer Regression"
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        view.load(URLRequest(url:URL(string:"plaude-chat://surface/controls.html")!))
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
        try png.write(to:root.appendingPathComponent("Artifacts/rea/"+name+".png"))
    }
    func check() async throws {
        _ = try await js("window.qaPanel={scene:'activity',locale:'zh-CN',activity:{expanded:{progress:true,folder:true,context:true},plan:[{content:'核对原版渲染组件',status:'completed'},{content:'连接真实数据',status:'in_progress'}],outputs:[{filePath:'/fixture/claude_intro.html',fileName:'claude_intro.html'}],references:[{filePath:'/fixture/SKILL.md',fileName:'SKILL.md'}],tools:[{name:'read_file',title:'读取文件',count:2}],sources:['https://example.com/reference']}};window.plaudeSidebarUpdate(JSON.parse(JSON.stringify(window.qaPanel)));void 0")
        await settle(350)
        metrics["panel"] = try await js("JSON.stringify({sections:[...document.querySelectorAll('[data-section-header]')].map(n=>({label:n.textContent,expanded:n.getAttribute('aria-expanded')})),text:document.querySelector('[data-testid=original-task-panel]')?.textContent,files:[...document.querySelectorAll('button')].filter(b=>b.textContent.includes('claude')).length})")
        _ = try await js("if(document.querySelectorAll('[data-section-header]').length!==3)throw Error('Original panel section component missing');[...document.querySelectorAll('button')].find(b=>b.textContent.toLowerCase().includes('claude')).click()")
        await settle(60)
        guard actions.contains(where:{$0["action"] as? String == "activityFile" && $0["value"] as? String == "/fixture/claude_intro.html"}) else{throw NSError(domain:"QA",code:1,userInfo:[NSLocalizedDescriptionKey:"Original file row action missing"])}
        _ = try await js("document.querySelectorAll('[data-section-header]')[1].click();window.qaPanel.activity.expanded.folder=false;window.plaudeSidebarUpdate(JSON.parse(JSON.stringify(window.qaPanel)));void 0")
        await settle(250)
        metrics["disclosure"] = try await js("JSON.stringify({expanded:document.querySelectorAll('[data-section-header]')[1].getAttribute('aria-expanded'),inert:document.querySelectorAll('[data-section-header]')[1].nextElementSibling.inert,rows:getComputedStyle(document.querySelectorAll('[data-section-header]')[1].nextElementSibling).gridTemplateRows})")
        _ = try await js("if(document.querySelectorAll('[data-section-header]')[1].getAttribute('aria-expanded')!=='false'||!document.querySelectorAll('[data-section-header]')[1].nextElementSibling.inert)throw Error('Closed original panel must leave its content inert');window.qaPanel.locale='ja-JP';window.plaudeSidebarUpdate(JSON.parse(JSON.stringify(window.qaPanel)));void 0")
        await settle(200)
        _ = try await js("if(!document.querySelector('[data-section-header]').textContent.includes('進捗'))throw Error('Panel Japanese localization missing');window.qaPanel.locale='zh-CN';window.qaPanel.activity.expanded.folder=true;window.plaudeSidebarUpdate(JSON.parse(JSON.stringify(window.qaPanel)));void 0")
        await settle(250)
        try await snapshot("task-panel-original-webkit")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "activity-panel-webkit-validation.json"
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

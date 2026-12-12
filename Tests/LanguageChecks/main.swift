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
        view = WKWebView(frame:NSRect(x:0,y:0,width:840,height:1024),configuration:configuration)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "Plaude Renderer Regression"
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        view.load(URLRequest(url:URL(string:"plaude-chat://surface/sidebar.html")!))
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
        _ = try await js("window.qaLanguage={scene:'accountDocument',document:'language',mode:'chat',locale:'zh-CN',dark:false};window.plaudeSidebarUpdate(window.qaLanguage);void 0")
        await settle(500)
        metrics["languages"] = try await js("JSON.stringify({title:document.querySelector('h2')?.textContent,options:[...document.querySelectorAll('[role=radio]')].map(n=>({text:n.textContent,checked:n.getAttribute('aria-checked'),lang:n.lang})),search:document.querySelector('input[type=search]')!==null})")
        _ = try await js("if(document.querySelectorAll('[role=radio]').length!==3||document.body.textContent.includes('Français'))throw Error('Language picker must expose exactly three languages');document.querySelector('[role=radio]').focus();document.querySelector('[role=radio]').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true}));if(document.activeElement.lang!=='en-US')throw Error('Original arrow-key navigation failed');document.activeElement.click()")
        await settle(50)
        guard actions.contains(where:{$0["action"] as? String == "setLanguage" && $0["value"] as? String == "en-US"}) else{throw NSError(domain:"QA",code:1,userInfo:[NSLocalizedDescriptionKey:"Language switch bridge missing"])}
        _ = try await js("window.qaLanguage.locale='en-US';window.plaudeSidebarUpdate({...window.qaLanguage});void 0")
        await settle(100)
        metrics["english"] = try await js("JSON.stringify({title:document.querySelector('h2')?.textContent,checked:document.querySelector('[role=radio][aria-checked=true]')?.lang,transition:getComputedStyle(document.querySelector('[role=radio]')).transitionProperty})")
        try await snapshot("language-original-three-webkit")
        await settle(600)
        guard actions.contains(where:{$0["action"] as? String == "accountClose"}) else{throw NSError(domain:"QA",code:2,userInfo:[NSLocalizedDescriptionKey:"Language dialog exit transition did not close"])}
        _ = try await js("window.plaudeSidebarUpdate({scene:'sidebar',sessions:[]});void 0")
        await settle(100)
        _ = try await js("window.plaudeSidebarUpdate({...window.qaLanguage,locale:'ja-JP'});void 0")
        await settle(400)
        metrics["japanese"] = try await js("JSON.stringify({title:document.querySelector('h2')?.textContent,checked:document.querySelector('[role=radio][aria-checked=true]')?.lang,close:[...document.querySelectorAll('button')].find(b=>b.getAttribute('aria-label')==='閉じる')!==undefined})")
        _ = try await js("if(document.querySelector('h2')?.textContent!=='言語を選択'||document.querySelector('[role=radio][aria-checked=true]')?.lang!=='ja-JP')throw Error('Japanese locale failed')")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "language-webkit-validation.json"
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

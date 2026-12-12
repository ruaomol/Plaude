import AppKit
import WebKit

// Exercise the actual production bundle, CSS, custom scheme and lazy grammar
// modules in WKWebView. This does not read or mutate the user's conversations.
private final class LoadingTestWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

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
        view = WKWebView(frame:NSRect(x:0,y:0,width:840,height:1024),configuration:configuration)
        let origin = (NSScreen.screens.map { $0.frame.minX }.min() ?? 0) - view.frame.width - 64
        window = LoadingTestWindow(contentRect:view.frame.offsetBy(dx: origin, dy: 0),styleMask:[.borderless],backing:.buffered,defer:false)
        window.title = "Plaude Renderer Regression"
        window.contentView = view
        window.orderBack(nil)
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
        try png.write(to:root.appendingPathComponent("Artifacts/rea/"+name+".png"))
    }
    func check() async throws {
        _ = try await js("window.qaLoading={sessionID:'loading-fixture',mode:'chat',locale:'zh-CN',loading:true,bottomInset:170,dockTopInset:12,items:[],files:{},attachments:{}};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaLoading)));void 0")
        await settle(50)
        _ = try await js("window.qaLoading.loading=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaLoading)));void 0")
        await settle(100)
        _ = try await js("if(document.querySelector('[data-testid=spark-loading]'))throw Error('Short loads flashed the mark');window.qaLoading.loading=true;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaLoading)));void 0")
        await settle(230)
        metrics["entrance"] = try await js("JSON.stringify({mask:getComputedStyle(document.querySelector('[data-testid=spark-loading]')).maskImage,bottom:document.querySelector('[data-testid=spark-loading]').getBoundingClientRect().bottom,viewport:innerHeight,animated:document.querySelector('[data-cds-spark-strip]')!==null,visibleText:document.querySelector('[data-testid=spark-loading]').innerText,animations:document.getAnimations().map(a=>a.effect?.getTiming()?.duration)})")
        _ = try await js("if(document.querySelectorAll('[data-testid=spark-loading]').length!==1||getComputedStyle(document.documentElement).backgroundColor!=='rgb(252, 252, 251)')throw Error('One original loader and the light Claude canvas are required')")
        _ = try await js("const layer=document.querySelector('[data-testid=spark-loading]');if(!layer||getComputedStyle(layer).backgroundColor!=='rgba(0, 0, 0, 0)'||getComputedStyle(layer).maskImage==='none'||layer.getBoundingClientRect().bottom>innerHeight-169||!layer.querySelector('[data-cds-spark-strip]'))throw Error('Loading must use original animation and dock-safe mask')")
        try await snapshot("loading-original-entrance-webkit")
        await settle(700)
        try await snapshot("loading-original-waiting-webkit")
        metrics["waiting"] = try await js("JSON.stringify({animations:document.getAnimations().map(a=>({duration:a.effect?.getTiming()?.duration,iterations:a.effect?.getTiming()?.iterations===Infinity?'infinite':a.effect?.getTiming()?.iterations}))})")
        _ = try await js("window.qaLoading.loading=false;window.qaLoading.items=[{id:'u',kind:'user',text:'已恢复的对话'},{id:'r',kind:'assistant',text:'真实内容已就绪。'}];window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaLoading)));void 0")
        await settle(100)
        metrics["exit"] = try await js("JSON.stringify({retained:document.querySelector('[data-testid=spark-loading]')!==null,busy:document.querySelector('[data-testid=spark-loading]')?.getAttribute('aria-busy'),background:getComputedStyle(document.querySelector('[data-testid=spark-loading]')).backgroundColor,content:document.querySelector('.assistant-turn')?.textContent})")
        _ = try await js("if(document.querySelector('[data-testid=spark-loading]')?.getAttribute('aria-busy')!=='false')throw Error('Exit phase was cut off')")
        await settle(650)
        _ = try await js("if(document.querySelector('[data-testid=spark-loading]'))throw Error('Completed loading veil remained mounted');window.qaLoading={...window.qaLoading,sessionID:'reduced-loader',loading:true,reducedMotion:true,dark:true,items:[]};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaLoading)));void 0")
        await settle(350)
        _ = try await js("if(document.querySelector('[data-cds-spark-strip]'))throw Error('Reduced motion must use static source mark')")
        _ = try await js("if(document.querySelectorAll('[data-testid=spark-loading]').length!==1||getComputedStyle(document.documentElement).backgroundColor!=='rgb(21, 21, 21)')throw Error('One original loader and the dark Claude canvas are required')")
        metrics["reduced"] = try await js("JSON.stringify({staticMark:document.querySelector('[data-testid=spark-loading] [data-cds=Spark]')!==null})")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "loading-webkit-validation.json"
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

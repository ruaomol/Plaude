import AppKit
import WebKit

// Exercise the actual production bundle, CSS, custom scheme and lazy grammar
// modules in WKWebView. This does not read or mutate the user's conversations.
@MainActor final class Harness: NSObject, WKScriptMessageHandler, WKURLSchemeHandler {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let resources = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PLAUDE_RENDERER_TEST_RESOURCES"] ?? FileManager.default.currentDirectoryPath + "/.build")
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
        configuration.userContentController.add(self,name:"workspace")
        configuration.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('error',e=>window.webkit.messageHandlers.workspace.postMessage({action:'qaError',value:(e.error?.message||e.message)+' '+(e.error?.stack||e.filename||'')}));window.addEventListener('unhandledrejection',e=>window.webkit.messageHandlers.workspace.postMessage({action:'qaError',value:String(e.reason)}));",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        view = WKWebView(frame:NSRect(x:0,y:0,width:980,height:1100),configuration:configuration)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "Plaude Code Renderer Parity"
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
        view.load(URLRequest(url:URL(string:"plaude-chat://surface/workspace.html")!))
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
        try png.write(to:root.appendingPathComponent("Artifacts/rea/code-panels-20261023/"+name+".png"))
    }
    func check() async throws {
        let script=try String(contentsOf:root.appendingPathComponent("Tests/WorkspacePanelChecks/checks.js"),encoding:.utf8)
        metrics["checks"]=try await view.callAsyncJavaScript(script,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("workspace-files")
        // The 5.11492.5 session rail is exercised by DesktopWorkspace.
        window.setContentSize(NSSize(width:300,height:640))
        _ = try await js("window.plaudeWorkspaceUpdate({scene:'activity',locale:'zh-CN',sessionID:'qa-empty',activity:{plan:[],outputs:[],skills:[],references:[]}})")
        await settle(400)
        metrics["emptyActivity"] = try await view.callAsyncJavaScript("""
        const art=[...document.querySelectorAll('[aria-hidden]')].filter(element=>element.style.width&&element.querySelector('.workspace-illustration>svg'));
        if(art.length!==6)throw Error('Original three light/dark empty illustrations missing: '+art.length);
        if(!document.body.textContent.includes('较长任务的进度会显示在这里。'))throw Error('Original empty state was not localized');
        const dimensions=art.map(element=>[element.style.width,element.style.height]);
        if(!dimensions.some(([w,h])=>w==='117px'&&h==='66px')||!dimensions.some(([w,h])=>w==='63px'&&h==='43px')||!dimensions.some(([w,h])=>w==='114px'&&h==='56px'))throw Error('Original illustration dimensions changed');
        const ids=[...document.querySelectorAll('.workspace-illustration [id]')].map(element=>element.id);if(new Set(ids).size!==ids.length)throw Error('Inline SVG filter IDs collide');
        if(art.some(element=>getComputedStyle(element.querySelector('rect')).shapeRendering!=='geometricprecision'))throw Error('WebKit crispEdges aliasing was not corrected');
        const urls=art.map(element=>element.className); 
        if(document.documentElement.scrollWidth>innerWidth)throw Error('Empty activity overflows');
        return {illustrations:3,variants:6,inlineVectors:true,retinaScale:devicePixelRatio,uniqueFilterIDs:true,dimensions};
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("chat-empty-original")
        _ = try await js("window.plaudeWorkspaceUpdate({scene:'activity',locale:'zh-CN',dark:true,reducedMotion:true,sessionID:'qa-empty',activity:{}})")
        await settle(300);try await snapshot("chat-empty-original-dark")
        window.setContentSize(NSSize(width:980,height:1100))
        _ = try await js("window.plaudeWorkspaceUpdate({scene:'activity',locale:'en-US',sessionID:'qa-activity',activity:{plan:[{content:'Test execution chain',status:'completed'},{content:'Test skill loading',status:'completed'}],outputs:[{filePath:'/qa/selfcheck.txt',fileName:'selfcheck.txt',title:'Selfcheck'}],skills:['frontend-design']}})")
        await settle(500);try await snapshot("chat-progress")
        metrics["progress"]=try await js("JSON.stringify({skills:document.body.textContent.includes('frontend-design'),struck:[...document.querySelectorAll('*')].filter(e=>e.childNodes.length===1&&e.textContent==='Test execution chain').map(e=>getComputedStyle(e).textDecorationLine)})")
        metrics["diff"]=try await view.callAsyncJavaScript("""
        const patch='diff --git a/hello.js b/hello.js\\nindex 1234567..abcdef0 100644\\n--- a/hello.js\\n+++ b/hello.js\\n@@ -1,2 +1,2 @@\\n const old = 1;\\n-console.log(old);\\n+console.log(old + 1);\\n';
        window.plaudeWorkspaceUpdate({scene:'changes',locale:'en-US',branch:'main',git:true,additions:1,deletions:1,changes:[{path:'hello.js',revision:'a',additions:1,deletions:1,binary:false}],patches:{'hello.js:a:false':patch}});
        await new Promise(resolve=>setTimeout(resolve,1200));
        const diff=document.querySelector('[data-cds=FileDiff]');
        if(!diff)throw Error('Original FileDiff core not mounted');
        const host=diff.querySelector('diffs-container');
        if(!host?.shadowRoot?.textContent.includes('console'))throw Error('Original diff did not render its lines');
        const header=document.querySelector('.workspace-diff-file-header');
        if(header.getBoundingClientRect().height>40)throw Error('Original diff header wrapped vertically');
        return {core:'original',shadowDiff:true};
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("original-diff")
        metrics["terminal"] = try await view.callAsyncJavaScript("""
        const data=btoa(String.fromCharCode(...new TextEncoder().encode('Plaude terminal\\r\\n终端渲染验证\\r\\n')));
        window.plaudeWorkspaceUpdate({scene:'terminal',workspaceRoot:'/qa',locale:'zh-CN',output:[{sequence:1,data}]});
        await new Promise(resolve=>setTimeout(resolve,500));
        if(!document.querySelector('.xterm'))throw Error('Real terminal renderer did not mount');
        return {xterm:true};
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("workspace-terminal")
        window.setContentSize(NSSize(width:340,height:600))
        _ = try await js("window.plaudeWorkspaceUpdate({...window.qaFiles,dark:true,reducedMotion:true})")
        await settle(300);try await snapshot("workspace-files-dark-narrow")
        metrics["narrow"] = try await js("JSON.stringify({width:innerWidth,scrollWidth:document.documentElement.scrollWidth})")
        _ = try await js("if(document.documentElement.scrollWidth>innerWidth+1)throw Error('Workspace overflows narrow window');void 0")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["resourceRoot"]=resources.path;metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "code-panels-20261023/webkit-validation.json"
        if let data=try? JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:root.appendingPathComponent("Artifacts/rea/"+report))}
        print("Renderer checks: \(errors.isEmpty ? "completed" : "FAILED") \(errors)")
        exit(errors.isEmpty ? 0 : 1)
    }
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask){
        guard let url=task.request.url else{return}
        let base=resources.appendingPathComponent(url.host=="surface" ? "ChatSurface" : "ChatReference")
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

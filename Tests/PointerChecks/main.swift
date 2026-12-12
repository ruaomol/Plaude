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
        configuration.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('error',e=>window.webkit.messageHandlers.sidebar.postMessage({action:'qaError',value:e.error?.stack||e.message}));window.addEventListener('unhandledrejection',e=>window.webkit.messageHandlers.sidebar.postMessage({action:'qaError',value:String(e.reason)}));",injectionTime:.atDocumentStart,forMainFrameOnly:true))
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
        _ = try await js("window.plaudeSidebarUpdate({scene:'popup',locale:'zh-CN'});void 0")
        await settle(200)
        _ = try await js("if(document.querySelector('[role=menu]')||document.querySelector('nav'))throw Error('Inactive portal rendered interactive content')")
        for index in 0..<3 {
            _ = try await js("window.plaudeSidebarUpdate({scene:'popup',locale:'zh-CN',popup:'account',popupID:'cycle-\(index)',accountName:'本地工作区',anchor:{x:40,y:800,width:240,height:32}});void 0")
            await settle(300)
            _ = try await js("if(!document.querySelector('[role=menu]')||!document.querySelector('[role=menuitem]'))throw Error('Original menu did not open in retained portal');document.activeElement.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',code:'Escape',bubbles:true,cancelable:true}));void 0")
            await settle(450)
            guard actions.filter({$0["action"] as? String == "close"}).count == index+1 else { throw NSError(domain:"QA",code:1,userInfo:[NSLocalizedDescriptionKey:"Exit completion bridge was missing or duplicated"]) }
            _ = try await js("window.plaudeSidebarUpdate({scene:'popup',locale:'zh-CN'});void 0")
            await settle(50)
        }
        metrics["portalCycles"] = 3
        _ = try await js("window.plaudeSidebarUpdate({scene:'popup',locale:'zh-CN',popup:'account',popupID:'select-language',accountName:'本地工作区',anchor:{x:40,y:800,width:240,height:32}});void 0")
        await settle(300)
        _ = try await js("[...document.querySelectorAll('[role=menuitem]')].find(n=>n.textContent.includes('语言')).click();void 0")
        await settle(450)
        guard actions.filter({$0["action"] as? String == "account" && $0["value"] as? String == "language"}).count == 1 else { throw NSError(domain:"QA",code:2,userInfo:[NSLocalizedDescriptionKey:"Deferred selected action missing"]) }
        _ = try await js("window.plaudeSidebarUpdate({scene:'settingsNavigation',locale:'zh-CN',settingsPage:'general'});void 0")
        await settle(150)
        _ = try await js("if(document.querySelectorAll('button').length<5)throw Error('Settings navigation failed after menu teardown')")
        metrics["deferredSelection"] = true
        metrics["settingsNavigation"] = true
        metrics["settingsIconMotion"] = try await view.callAsyncJavaScript("""
        return await (async()=>{const result={};for(const name of ['Settings','Chart','Code','Computer','Smiley','Scroll','Connectors']){
          const wrapper=document.querySelector(`[data-settings-icon="${name}"]`),button=wrapper?.closest('button');
          if(!button)throw Error('Settings icon missing: '+name);
          button.focus();await new Promise(r=>setTimeout(r,400));
          const glyph=wrapper.querySelector('[data-cds=Icon]'),style=getComputedStyle(glyph);
          const transform=getComputedStyle(wrapper).transform,axis=style.getPropertyValue('--cds-anim').trim();
          if(transform==='none'&&Number(axis)!==100)throw Error('Settings icon has no focus motion: '+name+' '+axis);
          result[name]={transform,axis};
        }document.activeElement.blur();return JSON.stringify(result)})()
        """,arguments:[:],in:nil,contentWorld:.page)
        _ = try await js("window.plaudeSidebarUpdate({scene:'settingsNavigation',locale:'zh-CN',settingsPage:'general',reducedMotion:true});void 0")
        await settle(100)
        _ = try await js("document.querySelector('[data-settings-icon=Settings]').closest('button').focus();void 0")
        await settle(100)
        _ = try await js("if([...document.querySelectorAll('.settings-nav-icon')].some(n=>getComputedStyle(n).transform!=='none'))throw Error('Reduced settings motion still transforms glyphs')")
        metrics["reducedSettingsMotion"] = true
        _ = try await js("window.plaudeSidebarUpdate({scene:'sidebar',locale:'zh-CN',mode:'chat',page:'conversation',settings:{type:'all',status:'active',group:'none',sort:'recency'},selectedID:'one',sessions:[{id:'one',title:'交互检查'}]});void 0")
        await settle(200)
        metrics["palette"] = try await js("JSON.stringify({material:getComputedStyle(document.querySelector('.sidebar-content')).backgroundColor,selected:getComputedStyle(document.querySelector('[data-selected=focused]')).backgroundColor,cursor:getComputedStyle(document.querySelector('nav button')).cursor,newCircle:!!document.querySelector('.df-new-circle'),glyphs:document.querySelectorAll('[data-cds-anim]').length})")
        _ = try await js("if(getComputedStyle(document.querySelector('.sidebar-content')).backgroundColor!=='rgb(236, 236, 236)'||getComputedStyle(document.querySelector('nav button')).cursor!=='default')throw Error('Standalone sidebar fallback or desktop cursor mismatch')")
        try await snapshot("pointer-palette-webkit")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "pointer-webkit-validation.json"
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

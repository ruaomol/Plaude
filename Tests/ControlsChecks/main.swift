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
        _ = try await js("window.plaudeSidebarUpdate({scene:'deleteConfirmation',deleteIDs:['fixture'],deleteKind:'task'});void 0")
        await settle(700)
        metrics["deleteDialog"] = try await js("JSON.stringify({text:document.body.textContent,role:document.querySelector('[role=alertdialog]')?.getAttribute('role'),focused:document.activeElement?.textContent,animations:document.getAnimations().map(a=>({duration:a.effect?.getTiming().duration}))})")
        _ = try await js("if(!document.body.textContent.includes('删除任务')||!document.querySelector('[role=alertdialog]'))throw Error('Original confirmation dialog missing');[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='取消').click()")
        await settle(100)
        guard actions.contains(where:{$0["action"] as? String == "deleteCancel"}) else {throw NSError(domain:"QA",code:1,userInfo:[NSLocalizedDescriptionKey:"Cancellation bridge missing"])}
        _ = try await js("[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='删除').click()")
        await settle(100)
        metrics["deletePending"] = try await js("JSON.stringify({buttons:[...document.querySelectorAll('button')].map(b=>({text:b.textContent,disabled:b.disabled})),text:document.body.textContent})")
        guard let confirmation=actions.last(where:{$0["action"] as? String == "deleteConfirm"}),let token=confirmation["token"] as? String else{throw NSError(domain:"QA",code:2,userInfo:[NSLocalizedDescriptionKey:"Async confirm bridge missing"])}
        _ = try await view.callAsyncJavaScript("window.plaudeControlResult({token,success:true});",arguments:["token":token],in:nil,contentWorld:.page)
        await settle(150)
        let singleCancellations=actions.filter{$0["action"] as? String == "deleteCancel"}.count
        guard singleCancellations == 2 else { throw NSError(domain:"QA",code:4,userInfo:[NSLocalizedDescriptionKey:"Successful single deletion did not close"]) }
        _ = try await js("window.plaudeSidebarUpdate({scene:'deleteConfirmation',deleteIDs:['bulk-a','bulk-b','bulk-c'],deleteKind:'chat'});void 0")
        await settle(150)
        _ = try await js("if(!document.body.textContent.includes('3'))throw Error('Bulk deletion count missing');[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='删除').click();void 0")
        await settle(100)
        guard let bulk=actions.last(where:{$0["action"] as? String == "deleteConfirm"}),let bulkToken=bulk["token"] as? String else {throw NSError(domain:"QA",code:5)}
        let submissions=actions.filter{$0["action"] as? String == "deleteConfirm"}.count
        _ = try await js("[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='删除').click();void 0")
        await settle(100)
        guard actions.filter({$0["action"] as? String == "deleteConfirm"}).count == submissions else {throw NSError(domain:"QA",code:6,userInfo:[NSLocalizedDescriptionKey:"Pending deletion submitted twice"])}
        _ = try await js("window.plaudeSidebarUpdate({scene:'deleteConfirmation',deleteIDs:['bulk-c'],deleteKind:'chat'});void 0")
        _ = try await view.callAsyncJavaScript("window.plaudeControlResult({token,success:false,error:'1 项未完成：测试后端暂时不可用'});",arguments:["token":bulkToken],in:nil,contentWorld:.page)
        await settle(200)
        _ = try await js("if(!document.querySelector('[role=alert]')?.textContent.includes('1 项未完成'))throw Error('Partial failure was not shown in dialog');if(!document.querySelector('[role=alertdialog]'))throw Error('Failed deletion closed prematurely');[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='删除').click();void 0")
        await settle(100)
        guard let retry=actions.last(where:{$0["action"] as? String == "deleteConfirm"}),let retryToken=retry["token"] as? String,retryToken != bulkToken else {throw NSError(domain:"QA",code:7)}
        _ = try await view.callAsyncJavaScript("window.plaudeControlResult({token,success:true});",arguments:["token":retryToken],in:nil,contentWorld:.page)
        await settle(150)
        guard actions.filter({$0["action"] as? String == "deleteCancel"}).count == singleCancellations+1 else {throw NSError(domain:"QA",code:8,userInfo:[NSLocalizedDescriptionKey:"Successful bulk retry did not close"])}
        _ = try await js("window.plaudeSidebarUpdate({scene:'deleteConfirmation',deleteIDs:[]});void 0")
        await settle(350)
        _ = try await js("if(document.querySelector('[role=alertdialog]'))throw Error('Empty native selection retained modal')")
        metrics["bulkDeletion"] = ["duplicateBlocked":true,"partialFailureVisible":true,"retryClosed":true,"nativeDismissal":true]
        // Synthetic options are opaque backend IDs; no actual permission is granted.
        _ = try await js("window.plaudeSidebarUpdate({scene:'permission',permission:{id:'synthetic-approval',title:'Allow command execution?',symbol:'CommandLine',detail:'$ printf fixture',options:[{id:'opaque-deny',label:'Deny',kind:'reject_once'},{id:'opaque-once',label:'Allow once',kind:'allow_once'},{id:'opaque-session',label:'Always allow in this session',kind:'allow_always'}]}});void 0")
        await settle(650)
        metrics["earlyApprovalActions"] = actions.filter { $0["action"] as? String == "permission" }.count
        metrics["permission"] = try await js("JSON.stringify({text:document.body.textContent,html:document.querySelector('[data-testid=native-tool-approval-card]')?.outerHTML,buttons:[...document.querySelectorAll('button')].map(b=>({text:b.textContent,disabled:b.disabled})),height:document.querySelector('.permission-surface')?.getBoundingClientRect().height})")
        try await snapshot("permission-original-webkit")
        _ = try await js("const allow=[...document.querySelectorAll('button')].find(b=>b.textContent.includes('Allow once'));if(!allow)throw Error('Original approval buttons missing');allow.click()")
        await settle(100)
        guard actions.contains(where:{$0["action"] as? String == "permission" && $0["value"] as? String == "opaque-once"}) else{throw NSError(domain:"QA",code:3,userInfo:[NSLocalizedDescriptionKey:"Opaque permission option bridge missing"])}
        _ = try await js("window.plaudeSidebarUpdate({scene:'permission',permission:{id:'synthetic-detailed',title:'Review command details',symbol:'CommandLine',detail:'$ fixture command\\nline 2\\nline 3\\nline 4\\nline 5',options:[{id:'deny',label:'Deny',kind:'reject_once'},{id:'allow',label:'Allow once',kind:'allow_once'}]}});void 0")
        await settle(150)
        _ = try await js("const trigger=document.querySelector('[data-testid=native-tool-approval-card] button[aria-expanded]');if(!trigger)throw Error('Original approval detail disclosure missing');trigger.click()")
        await settle(300)
        metrics["details"] = try await js("JSON.stringify({expanded:document.querySelector('[data-testid=native-tool-approval-card] button[aria-expanded]')?.getAttribute('aria-expanded'),height:document.querySelector('.permission-surface')?.getBoundingClientRect().height})")
        _ = try await js("if(document.querySelector('[data-testid=native-tool-approval-card] button[aria-expanded]').getAttribute('aria-expanded')!=='true')throw Error('Original approval disclosure failed')")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "controls-webkit-validation.json"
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

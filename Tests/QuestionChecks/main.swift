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
        _ = try await js("""
        window.qaForm={itemID:'real-clarify-tool',requestID:'rpc-1',sessionID:'isolated-question',input:{questions:[
          {question:'这份总结主要给谁看？',choices:[{label:'团队内部同步',description:'默认大家有背景，重点放在进展与下一步。'},'给客户或外部方']},
          {question:'内容需要包含哪些部分？',multi_select:true,choices:['结论与判断','数据与图表','具体案例']},
          {question:'还有什么特别注意的？',choices:[]}]},pending:{message:'这份总结主要给谁看？',choices:['团队内部同步','给客户或外部方'],multiple:false}};
        window.plaudeSidebarUpdate({scene:'question',locale:'zh-CN',maxOptionsHeight:240,question:qaForm});void 0
        """)
        await settle(250)
        _ = try await js("if(!document.querySelector('.question-dock')||document.body.textContent.includes('未回答'))throw Error('Question is not interactive');document.querySelectorAll('.question-dock-option')[1].click();void 0")
        await settle(120)
        _ = try await js("if(!document.querySelector('.question-dock-header').textContent.includes('2 / 3'))throw Error('Single selection did not advance');document.querySelectorAll('.question-dock-option')[0].click();document.querySelectorAll('.question-dock-option')[1].click();void 0")
        await settle(100)
        _ = try await js("if(document.querySelectorAll('.question-dock-option[aria-pressed=true]').length!==2)throw Error('Multiple selection not retained');document.querySelector('[aria-label=上一题]').click();void 0")
        await settle(100)
        _ = try await js("if(document.querySelectorAll('.question-dock-option[aria-pressed=true]').length!==1||!document.querySelectorAll('.question-dock-option')[1].matches('[aria-pressed=true]'))throw Error('Back lost previous answer');document.querySelectorAll('.question-dock-option')[1].click();void 0")
        await settle(100)
        _ = try await js("if(document.querySelectorAll('.question-dock-option[aria-pressed=true]').length!==2)throw Error('Forward lost multiple answer')")
        try await snapshot("question-dock-multiple-webkit")
        _ = try await js("document.querySelector('.question-dock-footer [aria-label=下一题]').click();void 0")
        await settle(100)
        _ = try await js("if(!document.querySelector('textarea'))throw Error('Free text question has no field');var t=document.querySelector('textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'保留 2026 年的数据');t.dispatchEvent(new Event('input',{bubbles:true}));void 0")
        await settle(100)
        _ = try await js("var t=document.querySelector('textarea');t.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',code:'Enter',isComposing:true,bubbles:true}));void 0")
        await settle(100)
        guard actions.filter({$0["action"] as? String == "questionAnswers"}).isEmpty else {throw NSError(domain:"QA",code:1,userInfo:[NSLocalizedDescriptionKey:"Chinese composition submitted early"])}
        try await snapshot("question-dock-free-text-webkit")
        _ = try await js("document.querySelector('[aria-label=提交回答]').click();void 0")
        await settle(100)
        guard let submission=actions.last(where:{$0["action"] as? String == "questionAnswers"}),let token=submission["token"] as? String else {throw NSError(domain:"QA",code:2,userInfo:[NSLocalizedDescriptionKey:"Question batch missing"])}
        let replies=submission["replies"] as! [[String:Any]]
        precondition(replies[0]["answer"] as? String == "给客户或外部方")
        precondition(replies[1]["answer"] as? [String] == ["结论与判断","数据与图表"])
        precondition(replies[2]["answer"] as? String == "保留 2026 年的数据")
        _ = try await js("document.querySelectorAll('button').forEach(b=>b.click());void 0")
        await settle(100)
        precondition(actions.filter{$0["action"] as? String == "questionAnswers"}.count==1,"Duplicate batch submitted")
        _ = try await view.callAsyncJavaScript("window.plaudeControlResult({token,success:false,error:'连接中断，请重试'});",arguments:["token":token],in:nil,contentWorld:.page)
        await settle(100)
        _ = try await js("if(!document.body.textContent.includes('连接中断'))throw Error('Submission failure invisible');[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='重试').click();void 0")
        await settle(100)
        let retry=actions.last(where:{$0["action"] as? String == "questionAnswers"})!
        precondition((retry["replies"] as! NSArray).isEqual(to:replies),"Retry changed answers")
        _ = try await view.callAsyncJavaScript("window.plaudeControlResult({token,success:true});",arguments:["token":retry["token"]!],in:nil,contentWorld:.page)
        _ = try await js("window.plaudeSidebarUpdate({scene:'question',question:null});void 0")
        await settle(100)
        _ = try await js("if(document.querySelector('.question-dock'))throw Error('Completed dock did not disappear')")
        metrics["questionBatch"]=replies
        metrics["questionFlow"]=["singleAdvances":true,"multiRetained":true,"backRestores":true,"freeText":true,"chineseIME":true,"duplicateBlocked":true,"failureRetry":true,"successDismisses":true]
        _ = try await js("qaForm={...qaForm,itemID:'skip-tool',requestID:'skip-request'};window.plaudeSidebarUpdate({scene:'question',question:qaForm});void 0")
        await settle(100)
        for _ in 0..<3 {
            _ = try await js("[...document.querySelectorAll('button')].find(b=>b.textContent.trim()==='跳过').click();void 0")
            await settle(80)
        }
        let skipped=actions.last(where:{$0["action"] as? String == "questionAnswers"})!["replies"] as! [[String:Any]]
        precondition(skipped.allSatisfy{$0["answer"] is NSNull})
        _ = try await js("qaForm={...qaForm,itemID:'dismiss-tool',requestID:'dismiss-request'};window.plaudeSidebarUpdate({scene:'question',question:qaForm});void 0")
        await settle(100)
        _ = try await js("document.querySelector('[aria-label=关闭提问]').click();void 0")
        await settle(100)
        let dismissed=actions.last(where:{$0["action"] as? String == "questionAnswers"})!["replies"] as! [[String:Any]]
        precondition(dismissed.allSatisfy{$0["answer"] is NSNull})
        metrics["skipAndDismiss"] = true
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "question-dock-webkit-validation.json"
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

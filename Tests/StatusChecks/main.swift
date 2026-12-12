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
        view = WKWebView(frame:NSRect(x:0,y:0,width:840,height:1024),configuration:configuration)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable],backing:.buffered,defer:false)
        window.title = "Plaude Renderer Regression"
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
        try png.write(to:root.appendingPathComponent("Artifacts/rea/"+name+".png"))
    }
    func check() async throws {
        _ = try await js("""
        window.qaScene=()=>[...document.querySelectorAll('.transcript-scroll')].find(n=>getComputedStyle(n).display!=='none');
        window.qaQuery=s=>window.qaScene()?.querySelector(s);
        window.qaAll=s=>window.qaScene()?.querySelectorAll(s)||[];
        window.qaVisibleText=node=>{const clone=node.cloneNode(true);clone.querySelectorAll('.sr-only,[aria-hidden=true],[data-cds-findable]').forEach(n=>n.remove());return clone.textContent;};
        window.qaStatus={sessionID:'thinking-fixture',mode:'chat',locale:'zh-CN',busy:true,startedAt:Date.now()-8000,items:[{id:'u',kind:'user',text:'分析这个问题'},{id:'thought',kind:'thought',timestamp:Date.now()-8000,text:('检查现有状态和实际输出。\\n\\n').repeat(40)}],files:{},attachments:{}};
        window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0
        """)
        await settle(1000)
        metrics["singleThinkingOwner"] = try await js("JSON.stringify({timeline:window.qaQuery('.activity-group')?.innerText,status:window.qaVisibleText(window.qaQuery('[data-testid=session-turn-status-row]')),rows:window.qaAll('[data-testid=session-turn-status-row]').length})")
        try await snapshot("status-collapsed-thinking-webkit")
        _ = try await js("""
        if(window.qaAll('[data-testid=session-turn-status-row]').length!==1)throw Error('Expected one status owner');
        if(window.qaQuery('.activity-group').innerText.includes('正在思考'))throw Error('Timeline duplicated current thinking status');
        if(!window.qaVisibleText(window.qaQuery('[data-testid=session-turn-status-row]')).includes('正在思考'))throw Error('Missing current thinking status');
        if(!window.qaQuery('[data-testid=tool-status-pill]').textContent.includes('思考过程'))throw Error('Original thought summary missing');
        window.qaQuery('[data-testid=tool-status-pill]').click();void 0
        """)
        await settle(450)
        _ = try await js("if(window.qaQuery('[data-testid=timeline-text-toggle]'))throw Error('Live thoughts were clamped as completed history');window.qaThoughtNode=window.qaQuery('[data-timeline-text]');window.qaStatus.items[1].text+='继续分析当前输出的状态。';window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(120)
        metrics["liveThought"] = try await js("JSON.stringify({toggle:window.qaAll('[data-testid=timeline-text-toggle]').length,stableNode:window.qaThoughtNode===window.qaQuery('[data-timeline-text]'),deltaFade:document.getAnimations().some(a=>a.id==='delta-fade'),statusAnimations:document.getAnimations().map(a=>a.animationName||a.id)})")
        _ = try await js("if(window.qaThoughtNode!==window.qaQuery('[data-timeline-text]'))throw Error('Thought text remounted on a delta')")
        try await snapshot("status-single-thinking-webkit")
        _ = try await js("window.qaStatus.items[1].thoughtEndedAt=window.qaStatus.items[1].timestamp+8000;window.qaStatus.items.push({id:'prose',kind:'assistant',timestamp:Date.now(),text:'这是已经输出的正文。'});window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(700)
        metrics["thoughtToWriting"] = try await js("JSON.stringify({timeline:window.qaQuery('[data-testid=tool-status-pill]').textContent,status:window.qaVisibleText(window.qaQuery('[data-testid=session-turn-status-row]')),overflow:window.qaAll('[data-testid=timeline-text-toggle]').length})")
        _ = try await js("""
        if(!window.qaVisibleText(window.qaQuery('[data-testid=session-turn-status-row]')).includes('正在撰写'))throw Error('Prose incorrectly retained Thinking status');
        if(!window.qaQuery('[data-testid=tool-status-pill]').textContent.includes('8 秒'))throw Error('Observed thought duration missing');
        if(!window.qaQuery('[data-testid=timeline-text-toggle]'))throw Error('Completed thought overflow control missing');
        window.qaProse=window.qaQuery('.assistant-turn>.reference-prose-host');
        window.qaStatus.items.push({id:'read',kind:'tool',toolName:'read_file',label:'Read file',subject:'source.swift',timestamp:Date.now(),pending:true});window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0
        """)
        await settle(450)
        _ = try await js("""
        if(window.qaProse!==window.qaQuery('.assistant-turn>.reference-prose-host'))throw Error('Later tool moved prior prose into its timeline');
        if(window.qaAll('.activity-group').length!==2)throw Error('New activity reused a settled timeline');
        if(!window.qaVisibleText(window.qaQuery('[data-testid=session-turn-status-row]')).includes('正在读取 source.swift'))throw Error('Tool phase did not replace writing');
        window.qaStatus.items[3].pending=false;window.qaStatus.items[3].status='completed';window.qaStatus.items.push({id:'result',kind:'assistant',text:'完成。'});window.qaStatus.busy=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0
        """)
        await settle(500)
        _ = try await js("if(window.qaQuery('[data-testid=session-turn-status-row]'))throw Error('Live label remained after completion');if([...window.qaAll('[data-testid=tool-status-pill]')].some(n=>n.textContent.includes('步骤')))throw Error('Activity fell back to generic step counts')")
        metrics["chronologicalSegments"] = try await js("JSON.stringify({groups:window.qaAll('.activity-group').length,headers:[...window.qaAll('[data-testid=tool-status-pill]')].map(n=>n.textContent),statusRows:window.qaAll('[data-testid=session-turn-status-row]').length})")
        try await snapshot("status-completed-timeline-webkit")
        _ = try await js("window.qaStatus={...window.qaStatus,sessionID:'empty-thinking-fixture',busy:true,items:[{id:'u',kind:'user',text:'等待首个内容'},{id:'empty',kind:'thought',text:''}],startedAt:Date.now()};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(300)
        _ = try await js("if(window.qaAll('.activity-group').length!==0||window.qaAll('[data-testid=session-turn-status-row]').length!==1)throw Error('Empty thinking block rendered a placeholder timeline')")
        metrics["emptyThought"] = ["timelineHidden":true,"singleStatus":true]
        _ = try await js("window.qaStatus={sessionID:'status-fixture',mode:'chat',locale:'zh-CN',busy:true,startedAt:Date.now()-8000,items:[{id:'u',kind:'user',text:'创建 HTML 文件'},{id:'t',kind:'tool',toolName:'write_file',label:'Create file',subject:'preview.html',pending:true,status:'in_progress',writeCharacters:2531}],files:{},attachments:{}};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(1200)
        metrics["writing"] = try await js("JSON.stringify({text:window.qaQuery('[data-testid=session-turn-status-row]')?.textContent,renderer:window.qaQuery('[data-testid=session-turn-status-row] [data-cds=TurnStatus]')!==null,mark:window.qaQuery('[data-testid=TurnStatusClassicMark] svg')!==null,markAnimations:document.getAnimations().filter(a=>window.qaQuery('[data-testid=TurnStatusClassicMark]')?.contains(a.effect?.target)).map(a=>a.effect.getTiming().duration)})")
        _ = try await js("const status=window.qaQuery('[data-testid=session-turn-status-row]');if(!status||!status.textContent.includes('2,531')||!status.textContent.includes('字符')||!status.querySelector('[data-cds=TurnStatus]')||!status.querySelector('[data-testid=TurnStatusClassicMark] svg'))throw Error('Original status renderer, classic Spark or character suffix missing')")
        try await snapshot("status-original-writing-webkit")
        _ = try await js("window.qaStatus.items=window.qaStatus.items.slice(0,1);window.qaStatus.startedAt=Date.now()-65000;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(1200)
        metrics["thinking"] = try await js("JSON.stringify({text:window.qaQuery('[data-testid=session-turn-status-row]')?.textContent})")
        _ = try await js("if(!window.qaQuery('[data-testid=session-turn-status-row]').textContent.includes('较复杂'))throw Error('Original long-thinking clock transition missing');window.qaStatus.awaitingApproval=true;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(300)
        _ = try await js("if(!window.qaQuery('[data-testid=session-turn-status-row]').textContent.includes('等待你的批准'))throw Error('Approval phase did not replace thinking label');window.qaStatus.busy=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaStatus)));void 0")
        await settle(250)
        _ = try await js("if(window.qaQuery('[data-testid=session-turn-status-row]'))throw Error('Busy status remained after turn completion')")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = "status-webkit-validation.json"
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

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
        if CommandLine.arguments.contains("--spark") { try await sparkRegression(); return }
        if CommandLine.arguments.contains("--scroll") { try await scrollRegression(); return }
        if CommandLine.arguments.contains("--perf") { try await benchmark(); return }
        _ = try await js("window.qaScene=()=>[...document.querySelectorAll('.transcript-scroll')].find(n=>getComputedStyle(n).display!=='none');window.qaQuery=s=>window.qaScene()?.querySelector(s);window.qaAll=s=>window.qaScene()?.querySelectorAll(s)||[];void 0")
        let fixture=try String(contentsOf:root.appendingPathComponent("Tests/Fixtures/renderer-reference.json"),encoding:.utf8)
        _ = try await js("window.qaFixture=\(fixture);window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        for _ in 0..<60 {
            await settle(200)
            if (try await js("window.qaAll('.katex').length>0&&window.qaAll('pre code span[style]').length>5") as? Bool)==true {break}
        }
        metrics["history"] = try await js("JSON.stringify({syntaxTokens:window.qaAll('pre code span[style]').length,math:window.qaAll('.katex').length,copyButtons:window.qaAll('[data-testid=code-block-copy]').length,tables:window.qaAll('table').length,paragraphs:window.qaAll('.font-claude-response-body').length,tableBreaks:window.qaAll('td br').length,clippedCode:getComputedStyle(window.qaQuery('pre')).whiteSpace,codeText:window.qaQuery('pre code').textContent})")
        _ = try await js("if(window.qaAll('pre code span[style]').length<5||window.qaAll('.katex').length!==2||!window.qaQuery('td br'))throw Error('Original syntax/math/table rendering failed')")
        try await snapshot("renderer-history-webkit")
        _ = try await js("window.qaQuery('[data-testid=tool-status-pill]').click()")
        await settle(700)
        metrics["timeline"] = try await js("JSON.stringify({text:window.qaQuery('section.activity-group').textContent,thoughtToggle:window.qaAll('[data-testid=timeline-text-toggle]').length,caret:window.qaAll('[data-testid=tool-row-caret]').length})")
        _ = try await js("if(!window.qaQuery('[data-testid=timeline-text-toggle]'))throw Error('Thought overflow control missing')")
        _ = try await js("window.qaQuery('[data-testid=timeline-text-toggle]')?.click();window.qaQuery('[data-testid=tool-row-header]')?.click()")
        await settle(450)
        metrics["expanded"] = try await js("JSON.stringify({height:window.qaQuery('[data-timeline-text]>div').style.maxHeight,toolExpanded:window.qaQuery('[data-testid=tool-row-header]')?.getAttribute('aria-expanded')})")
        _ = try await js("window.qaQuery('[data-testid=code-block-copy]').click();window.qaQuery('[data-testid=code-block-copy]').focus()")
        await settle(100)
        metrics["copy"] = try await js("JSON.stringify({status:window.qaQuery('[data-testid=code-block-copy]').parentElement.parentElement.textContent,opacity:getComputedStyle(window.qaQuery('[data-testid=code-block-copy]').closest('.sticky')).opacity})")
        _ = try await js("if(window.qaQuery('[data-testid=tool-row-header]').getAttribute('aria-expanded')!=='true')throw Error('Original tool expansion failed')")
        try await snapshot("renderer-expanded-webkit")
        // Capture real r_ refs and WAAPI delta-fade while progressively appending.
        _ = try await js("window.qaFixture={...window.qaFixture,sessionID:'stream-check',busy:true,items:[{id:'u',kind:'user',text:'流式检查'},{id:'r',kind:'assistant',text:''}]};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(200)
        for text in ["第一段流式输出，", "第一段流式输出，包含 **强调** 和中文。\n\n", "第一段流式输出，包含 **强调** 和中文。\n\n第二段继续渐显。"] {
            let value=String(data:try JSONSerialization.data(withJSONObject:[text]),encoding:.utf8)!
            _ = try await js("window.qaFixture.items[1].text=\(value)[0];window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
            await settle(220)
        }
        metrics["stream"] = try await js("JSON.stringify({text:window.qaQuery('.assistant-turn').textContent,deltas:window.qaAll('[data-newtext-seq]').length,animations:document.getAnimations().map(a=>({id:a.id,duration:a.effect?.getTiming().duration}))})")
        _ = try await js("if(!window.qaQuery('[data-newtext-seq]')||!document.getAnimations().some(a=>a.id==='delta-fade'))throw Error('Original streaming refs or delta-fade missing')")
        metrics["completionTransition"] = try await view.callAsyncJavaScript("""
        window.qaPersistentTurnMark=window.qaQuery('[data-turn-mark=working]');
        const before=window.qaPersistentTurnMark.getBoundingClientRect().width;
        window.qaFixture.busy=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        const frames=[],start=performance.now();
        while(performance.now()-start<450){
            await new Promise(requestAnimationFrame);
            const mark=window.qaQuery('[data-turn-mark=settled]');
            if(mark){if(mark!==window.qaPersistentTurnMark)throw Error('Completion replaced the actual mark');const r=mark.getBoundingClientRect(),glyph=mark.querySelector('.turn-mark-art').getBoundingClientRect();if(Math.abs(glyph.width-r.width)>.5)throw Error('Artwork must resize continuously with its container');frames.push({ms:performance.now()-start,width:r.width,glyphWidth:glyph.width,x:r.x,y:r.y});}
        }
        if(Math.abs(before-20)>0.5||!frames.some(f=>f.width>20.5&&f.width<31.5)||Math.abs(frames.at(-1)?.width-32)>0.5)throw Error('Completion mark must grow through intermediate sizes from 20px to 32px');
        return {before,frames};
        """,arguments:[:],in:nil,contentWorld:.page)
        await settle(700)
        metrics["settled"] = try await js("JSON.stringify({text:window.qaQuery('.assistant-turn').textContent,deltaAnimations:document.getAnimations().filter(a=>a.id==='delta-fade').length})")
        metrics["restartTransition"] = try await view.callAsyncJavaScript("""
        const before=window.qaQuery('[data-turn-mark=settled]').getBoundingClientRect().width;
        window.qaFixture.busy=true;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        const frames=[],start=performance.now();
        while(performance.now()-start<450){
            await new Promise(requestAnimationFrame);
            const mark=window.qaQuery('[data-turn-mark=working]');
            if(mark){if(mark!==window.qaPersistentTurnMark)throw Error('Restart replaced the actual mark');const r=mark.getBoundingClientRect();frames.push({ms:performance.now()-start,width:r.width,x:r.x,y:r.y});}
        }
        if(Math.abs(before-32)>0.5||!frames.some(f=>f.width>20.5&&f.width<31.5)||Math.abs(frames.at(-1)?.width-20)>0.5)throw Error('Restarted turn must shrink smoothly from 32px to 20px');
        return {before,frames};
        """,arguments:[:],in:nil,contentWorld:.page)
        _ = try await js("window.qaFixture.busy=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(400)
        metrics["nextTurnTransition"] = try await view.callAsyncJavaScript("""
        const before=window.qaQuery('[data-turn-mark=settled]').getBoundingClientRect().width;
        window.qaFixture.busy=true;
        window.qaFixture.items.push({id:'next-user',kind:'user',text:'继续说说'},{id:'next-thought',kind:'thought',text:'正在思考下一轮。'});
        window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        const frames=[],start=performance.now();
        while(performance.now()-start<450){
            await new Promise(requestAnimationFrame);
            const mark=window.qaQuery('[data-turn-mark=working]');
            if(mark){if(mark!==window.qaPersistentTurnMark)throw Error('New turn replaced the actual mark');const r=mark.getBoundingClientRect();frames.push({ms:performance.now()-start,width:r.width,x:r.x,y:r.y});}
        }
        if(Math.abs(before-32)>0.5||!frames.some(f=>f.width>20.5&&f.width<31.5)||Math.abs(frames.at(-1)?.width-20)>0.5)throw Error('New user turn must retain the previous mark identity and shrink from 32px to 20px');
        if(window.qaAll('[data-turn-mark]').length!==1)throw Error('Only the current turn should retain a status mark');
        return {before,frames};
        """,arguments:[:],in:nil,contentWorld:.page)
        _ = try await js("window.qaFixture={...window.qaFixture,reducedMotion:true,busy:true,items:[{id:'u',kind:'user',text:'减少动态效果'},{id:'r',kind:'assistant',text:'完整显示，不逐字等待。'}]};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(80)
        metrics["reducedMotion"] = try await js("JSON.stringify({text:window.qaQuery('.assistant-turn').textContent,deltas:window.qaAll('[data-newtext-seq]').length})")
        _ = try await js("if(!window.qaQuery('.assistant-turn').textContent.includes('完整显示，不逐字等待。'))throw Error('Reduced motion did not reveal full text')")
        metrics["completionReducedMotion"] = try await view.callAsyncJavaScript("""
        window.qaFixture.busy=false;window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        const mark=window.qaQuery('[data-turn-mark=settled]'),width=mark.getBoundingClientRect().width,transform=getComputedStyle(mark).transform;
        if(Math.abs(width-32)>0.5||transform!=='none')throw Error('Reduced motion must settle immediately without a scale animation: '+width+' / '+transform);
        return {width,transform};
        """,arguments:[:],in:nil,contentWorld:.page)
        metrics["nextTurnReducedMotion"] = try await view.callAsyncJavaScript("""
        window.qaFixture.busy=true;
        window.qaFixture.items.push({id:'reduced-next-user',kind:'user',text:'继续'},{id:'reduced-next-thought',kind:'thought',text:'正在思考。'});
        window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)));
        await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        const mark=window.qaQuery('[data-turn-mark=working]'),width=mark.getBoundingClientRect().width,transform=getComputedStyle(mark).transform;
        if(Math.abs(width-20)>0.5||transform!=='none')throw Error('Reduced motion must start the next turn at 20px without scaling');
        return {width,transform};
        """,arguments:[:],in:nil,contentWorld:.page)
        metrics["restoredMark"] = try await view.callAsyncJavaScript("""
        window.plaudeUpdate({...window.qaFixture,sessionID:'restored-mark',busy:false,reducedMotion:false,items:[{id:'history-user',kind:'user',text:'历史消息'},{id:'history-response',kind:'assistant',text:'已经完成的历史回复。'}]});
        await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        const mark=window.qaQuery('[data-turn-mark=settled]'),width=mark.getBoundingClientRect().width,transform=getComputedStyle(mark).transform;
        if(Math.abs(width-32)>0.5||transform!=='none')throw Error('Opening another conversation must not inherit the previous mark animation');
        return {width,transform};
        """,arguments:[:],in:nil,contentWorld:.page)
        // Current Code Alluvium word fade; Cowork keeps its separate projection.
        _ = try await js("window.qaFixture={...window.qaFixture,sessionID:'code-stream-check',mode:'code',font:'sans',textSize:14,reducedMotion:false,busy:true,items:[{id:'u',kind:'user',text:'Code streaming'},{id:'r',kind:'assistant',text:''}]};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(120)
        _ = try await js("window.qaFixture.items[1].text='Original Code word wave keeps every complete word while streaming the answer.\\n\\nSecond paragraph.';window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(220)
        metrics["codeWave"] = try await js("JSON.stringify({runs:window.qaAll('[data-alluvium] [data-wf]').length,animations:document.getAnimations().map(a=>a.animationName),text:window.qaQuery('.assistant-turn').textContent})")
        _ = try await js("if(!window.qaQuery('[data-alluvium] [data-wf]'))throw Error('Original Code Alluvium word fade missing')")
        _ = try await js("window.qaFixture=\(fixture);window.qaFixture={...window.qaFixture,sessionID:'tool-window-check',busy:true,items:window.qaFixture.items.slice(0,-1)};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(300)
        metrics["liveTools"] = try await js("JSON.stringify({headers:window.qaAll('[data-testid=tool-row-header]').length,text:window.qaQuery('.activity-group').textContent})")
        _ = try await js("if(window.qaAll('[data-testid=tool-row-header]').length!==3)throw Error('Original collapsed timeline did not retain three tools')")
        _ = try await js("window.qaFixture={...window.qaFixture,sessionID:'delivery-check',busy:false,mode:'chat',items:[{id:'u',kind:'user',text:'Create preview'},{id:'t',kind:'tool',toolName:'write_file',label:'Create file',subject:'preview.html',pending:false,status:'completed'},{id:'r',kind:'assistant',text:'Preview is ready.'}],files:{u:[{id:'fixture-file',title:'Preview card',name:'preview.html',ext:'html',displayType:'HTML',appName:'Browser'},{id:'tool-image',title:'Tool screenshot',name:'screenshot.png',ext:'png',isToolPreview:true,thumbnail:'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aV1kAAAAASUVORK5CYII='}]}};window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaFixture)))")
        await settle(300)
        metrics["previewCard"] = try await js("JSON.stringify({kind:window.qaQuery('[data-sheet-kind]')?.dataset.sheetKind,title:window.qaQuery('[data-sheet-kind]')?.textContent,parts:window.qaAll('.sheet-card-part').length,transition:getComputedStyle(window.qaQuery('[data-sheet-kind]')).transitionProperty})")
        _ = try await js("if(window.qaAll('[data-sheet-kind]').length!==1||window.qaQuery('[data-sheet-kind]')?.dataset.sheetKind!=='html'||!window.qaQuery('[data-sheet-kind]').textContent.includes('Preview card'))throw Error('Original artifact card state/type failed');window.qaQuery('[data-testid=other-card-open]').focus()")
        metrics["previewFocus"] = try await js("JSON.stringify({shadow:getComputedStyle(window.qaQuery('[data-sheet-kind]')).boxShadow,focused:document.activeElement?.getAttribute('data-testid')})")
        _ = try await js("window.qaQuery('[data-testid=other-card-open]').click()")
        await settle(50)
        guard actions.contains(where:{$0["action"] as? String == "file" && $0["value"] as? String == "fixture-file"}) else {throw NSError(domain:"QA",code:4,userInfo:[NSLocalizedDescriptionKey:"Original preview card open bridge failed"])}
        try await snapshot("preview-card-original-webkit")
        finish(error:nil)
    }
    func sparkRegression() async throws {
        _ = try await js("""
        window.qaScene=()=>document.querySelector('[data-session=spark-repair]');
        window.qaSparkFixture={sessionID:'spark-repair',mode:'chat',textSize:16,locale:'zh-CN',busy:true,items:[{id:'spark-u',kind:'user',text:'今天 AI 圈新闻'},{id:'spark-thought',kind:'thought',text:'先核对信息。'},{id:'spark-intro',kind:'assistant',text:'我先查一下今天的资讯。'},{id:'spark-tool',kind:'tool',toolName:'skill_view',label:'Read skill',pending:false,status:'completed'},{id:'spark-answer',kind:'assistant',text:'正在整理查到的内容。'}]};
        window.plaudeUpdate(window.qaSparkFixture);
        """)
        await settle(350)
        metrics["originalSparkSequence"] = try await view.callAsyncJavaScript("""
        const scene=window.qaScene(),mark=scene.querySelector('[data-turn-mark=working]');
        if(!mark)throw Error('Working mark missing');
        window.qaSparkNode=mark;
        const sheets=new Set(),transforms=new Set(),start=performance.now();
        while(performance.now()-start<5400){
            await new Promise(requestAnimationFrame);
            const sprite=mark.querySelector('[data-testid=TurnStatusLeftMark] svg');
            if(sprite){sheets.add(sprite.getAttribute('viewBox')+'|'+sprite.innerHTML.slice(0,90));transforms.add(getComputedStyle(sprite.parentElement).transform);}
        }
        if(sheets.size<3||transforms.size<10)throw Error('Thinking must play the original multi-sheet sequence, not a single breathing loop: '+sheets.size+'/'+transforms.size);
        return {distinctSheets:sheets.size,distinctSpriteFrames:transforms.size,sheets:[...sheets]};
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("spark-original-sequence-webkit")
        metrics["shortReplyLayout"] = try await view.callAsyncJavaScript("""
        const scene=window.qaScene(),main=scene.querySelector('main'),mark=scene.querySelector('[data-turn-mark=working]'),slot=scene.querySelector('.turn-mark-slot');
        const paragraph=scene.querySelector('.assistant-turn .reference-prose-host p');
        if(!paragraph)throw Error('No text block for the short-reply regression');
        const rootHeight=main.offsetHeight,before=slot.getBoundingClientRect().top;
        paragraph.style.paddingBottom='160px';
        await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        const frames=[],start=performance.now();
        while(performance.now()-start<260){await new Promise(requestAnimationFrame);const m=mark.getBoundingClientRect(),s=slot.getBoundingClientRect();frames.push({top:m.top,slot:s.top,delta:Math.abs(m.top-s.top)});}
        if(main.offsetHeight!==rootHeight)throw Error('Fixture must retain the outer min-height while inner content grows');
        if(slot.getBoundingClientRect().top-before<150)throw Error('Fixture did not move the inner status row');
        if(Math.max(...frames.map(f=>f.delta))>1)throw Error('Mark detached from the status row after inner layout changed');
        paragraph.style.paddingBottom='0px';await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        if(Math.abs(mark.getBoundingClientRect().top-slot.getBoundingClientRect().top)>1)throw Error('Mark did not follow shrinking content');
        return {outerHeight:rootHeight,statusMoved:frames[0].slot-before,maxDrift:Math.max(...frames.map(f=>f.delta)),frames};
        """,arguments:[:],in:nil,contentWorld:.page)
        _ = try await js("window.qaScene().querySelector('[data-testid=tool-status-pill]').click()")
        await settle(500)
        metrics["expandedThoughtAlignment"] = try await js("JSON.stringify({delta:Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top),sameMark:window.qaScene().querySelector('[data-turn-mark=working]')===window.qaSparkNode})")
        _ = try await js("if(Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top)>1)throw Error('Expanding thoughts detached the working mark')")
        for index in 1...5 {
            _ = try await js("window.qaSparkFixture.items.at(-1).text='正在整理查到的内容。'+('进一步核对来源和发布时间。'.repeat(\(index * 3)));window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaSparkFixture)))")
            await settle(50)
        }
        await settle(100)
        _ = try await js("if(Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top)>1)throw Error('Streaming text detached the working mark')")
        view.setFrameSize(NSSize(width:420,height:700))
        await settle(300)
        metrics["narrowStreamingAlignment"] = try await js("JSON.stringify({delta:Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top),sameMark:window.qaScene().querySelector('[data-turn-mark=working]')===window.qaSparkNode})")
        _ = try await js("if(Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top)>1)throw Error('Resizing the conversation detached the working mark')")
        view.setFrameSize(NSSize(width:840,height:1024))
        await settle(150)
        _ = try await js("window.qaSparkFixture.items.push({id:'spark-live-tool',kind:'tool',toolName:'terminal',pending:true,label:'Fetch news'});window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaSparkFixture)))")
        await settle(1700)
        metrics["originalToolAnimation"] = try await js("JSON.stringify({sameMark:window.qaScene().querySelector('[data-turn-mark=working]')===window.qaSparkNode,viewBox:window.qaSparkNode.querySelector('[data-testid=TurnStatusLeftMark] svg')?.getAttribute('viewBox'),delta:Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top)})")
        _ = try await js("if(window.qaScene().querySelector('[data-turn-mark=working]')!==window.qaSparkNode||window.qaSparkNode.querySelector('[data-testid=TurnStatusLeftMark] svg')?.viewBox.baseVal.width!==160)throw Error('Tool execution must hand off to the original node animation on the same mark')")
        try await snapshot("spark-original-tool-webkit")
        _ = try await js("window.qaSparkFixture.busy=false;window.qaSparkFixture.items.at(-1).pending=false;window.qaSparkFixture.items.at(-1).status='completed';window.qaSparkFixture.items.push({id:'spark-stopped',kind:'notice',text:'Stopped'});window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaSparkFixture)))")
        await settle(500)
        metrics["stoppedPartialReply"] = try await js("JSON.stringify({sameMark:window.qaScene().querySelector('[data-turn-mark=settled]')===window.qaSparkNode,width:window.qaSparkNode.getBoundingClientRect().width,notice:window.qaScene().querySelector('.turn-notice')?.textContent,delta:Math.abs(window.qaSparkNode.getBoundingClientRect().top-window.qaScene().querySelector('.turn-mark-slot').getBoundingClientRect().top)})")
        _ = try await js("if(window.qaScene().querySelector('[data-turn-mark=settled]')!==window.qaSparkNode||Math.abs(window.qaSparkNode.getBoundingClientRect().width-32)>.5||window.qaScene().querySelector('.turn-notice')?.textContent!=='已停止')throw Error('Stopping after intermediate output must retain the final mark and localized notice')")
        try await snapshot("spark-stopped-partial-webkit")
        finish(error:nil)
    }
    func scrollRegression() async throws {
        _ = try await js("""
        window.qaScrollFixture={sessionID:'cold-scroll-history',mode:'chat',textSize:16,bottomInset:130,busy:false,items:Array.from({length:70},(_,i)=>[{id:'scroll-u'+i,kind:'user',text:'历史问题 '+i},{id:'scroll-r'+i,kind:'assistant',text:Array.from({length:2+(i%6)*3},(_,p)=>'第 '+i+' 轮，第 '+p+' 段。'+('这是一段较长的历史回复，用来验证上方尚未完成布局时的连续滚动。'.repeat(5))).join('\\n\\n')}]).flat()};window.plaudeUpdate(window.qaScrollFixture);
        """)
        await settle(350)
        metrics["coldHistory"] = try await js("JSON.stringify({rows:document.querySelectorAll('[data-turn-id]').length,warmed:document.querySelectorAll('[data-transcript-warmed]').length})")
        for _ in 0..<18 {
            _ = try await js("(()=>{const s=document.querySelector('[data-session=cold-scroll-history]');s.dispatchEvent(new WheelEvent('wheel',{deltaY:-700,bubbles:true}));s.scrollBy(0,-700);})()")
            await settle(24)
        }
        await settle(100)
        metrics["lateUpperLayout"] = try await view.callAsyncJavaScript("""
        const s=document.querySelector('[data-session=cold-scroll-history]'),v=s.getBoundingClientRect();
        const held=[...s.querySelectorAll('.reference-prose-host p')].find(p=>{const r=p.getBoundingClientRect();return r.top>v.top+10&&r.bottom<v.bottom-130});
        if(!held)throw Error('No visible paragraph after fast upward scroll');
        const row=held.closest('[data-turn-id]').parentElement,above=row.previousElementSibling;
        if(!above?.querySelector('[data-turn-id]'))throw Error('No preceding lazy row to finish loading');
        const before=held.getBoundingClientRect().top,scrollBefore=s.scrollTop;
        above.style.paddingBottom='700px';
        await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        const frames=[],start=performance.now();
        while(performance.now()-start<350){await new Promise(requestAnimationFrame);frames.push({top:held.getBoundingClientRect().top,scrollTop:s.scrollTop});}
        const drift=Math.max(...frames.map(f=>Math.abs(f.top-before)));
        if(drift>1)throw Error('Late upper content must preserve the reading anchor: '+drift);
        above.style.paddingBottom='0px';await new Promise(requestAnimationFrame);await new Promise(requestAnimationFrame);
        if(Math.abs(held.getBoundingClientRect().top-before)>1)throw Error('Upper content shrinking moved the reading anchor');
        if(s.scrollHeight-s.clientHeight-s.scrollTop<200)throw Error('Reading earlier messages unexpectedly pinned to the bottom');
        return {before,scrollBefore,scrollAfter:frames.at(-1).scrollTop,drift,frames,warmed:s.querySelectorAll('[data-transcript-warmed]').length,rows:s.querySelectorAll('[data-turn-id]').length};
        """,arguments:[:],in:nil,contentWorld:.page)
        try await snapshot("scroll-upper-loading-webkit")
        finish(error:nil)
    }
    func benchmark() async throws {
        _ = try await js("""
        window.qaHistories=['history-a','history-b'].map(sessionID=>({sessionID,mode:'chat',textSize:16,items:Array.from({length:80},(_,i)=>[{id:sessionID+'-u'+i,kind:'user',text:'历史消息 '+i},{id:sessionID+'-r'+i,kind:'assistant',text:('这是一段用于测量的历史正文，包含 **强调**、`inline code`。\\n\\n').repeat(8)+'\\n| 项目 | 内容 |\\n|---|---|\\n| A | 表格内容 |'}]).flat(),files:{},attachments:{}}));
        window.qaPaint=async index=>{const start=performance.now();let commit;const observer=new MutationObserver(()=>{commit??=performance.now()-start});observer.observe(document.getElementById('root'),{childList:true,attributes:true,subtree:true});window.plaudeUpdate(JSON.parse(JSON.stringify(window.qaHistories[index])));await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));observer.disconnect();return {paintMs:performance.now()-start,commitMs:commit};};void 0;
        """)
        metrics["coldMs"] = try await view.callAsyncJavaScript("return await window.qaPaint(0)",arguments:[:],in:nil,contentWorld:.page)
        await settle(300)
        _ = try await js("window.qaRetained=document.querySelector('.conversation-turn');window.qaRetained.dataset.qaRetained='yes';const scroller=document.querySelector('.transcript-scroll');scroller.dispatchEvent(new WheelEvent('wheel',{deltaY:-200,bubbles:true}));scroller.scrollTop=1000")
        // Let newly visible history obtain its real height before recording the
        // retained position. Layout compensation may change the numeric offset
        // while preserving exactly the text the user is reading.
        await settle(200)
        _ = try await js("const s=document.querySelector('[data-session=history-a]');window.qaScrollTop=s.scrollTop;window.qaReading=[...s.querySelectorAll('.reference-prose-host p')].find(p=>p.getBoundingClientRect().top>10&&p.getBoundingClientRect().top<200);window.qaReadingTop=window.qaReading?.getBoundingClientRect().top")
        metrics["secondMs"] = try await view.callAsyncJavaScript("return await window.qaPaint(1)",arguments:[:],in:nil,contentWorld:.page)
        await settle(300)
        metrics["returnMs"] = try await view.callAsyncJavaScript("return await window.qaPaint(0)",arguments:[:],in:nil,contentWorld:.page)
        metrics["dom"] = try await js("JSON.stringify({retained:document.querySelector('[data-qa-retained=yes]')===window.qaRetained,scrollBefore:window.qaScrollTop,scrollAfter:document.querySelector('[data-session=history-a]').scrollTop,readingTopBefore:window.qaReadingTop,readingTopAfter:window.qaReading?.getBoundingClientRect().top,turns:document.querySelectorAll('.conversation-turn').length,lazyRows:document.querySelectorAll('[class*=content-visibility]').length})")
        _ = try await js("if(document.querySelector('[data-qa-retained=yes]')!==window.qaRetained||Math.abs(document.querySelector('[data-session=history-a]').scrollTop-window.qaScrollTop)>2||!window.qaReading?.isConnected||Math.abs(window.qaReading.getBoundingClientRect().top-window.qaReadingTop)>1)throw Error('Retained history or scroll restoration failed')")
        finish(error:nil)
    }
    func finish(error:String?){
        if let error {errors.append(error)}
        for (key,value) in metrics {
            if let text=value as? String,let data=text.data(using:.utf8),let json=try? JSONSerialization.jsonObject(with:data) {metrics[key]=json}
        }
        metrics["errors"]=errors;metrics["loadedModules"]=requests.sorted();metrics["actions"]=actions
        let report = CommandLine.arguments.contains("--perf") ? "history-perf-" + (ProcessInfo.processInfo.environment["PERF_LABEL"] ?? "after") + ".json" : CommandLine.arguments.contains("--spark") ? "spark-repair-webkit-validation.json" : CommandLine.arguments.contains("--scroll") ? "scroll-webkit-validation.json":"renderer-webkit-validation.json"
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

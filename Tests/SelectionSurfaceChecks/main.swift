import AppKit
import WebKit
import PiKit

// Synthetic transcript/draft only. --live runs the exact native controller
// and owned Pi model; the default run deterministically checks UI edges.
@MainActor final class AppStore {
    var transcript = Transcript()
    var currentModelID = "", profile = "default", draft = "保留已有草稿"
    var quoteDrafts = SelectionQuoteDrafts()
    var quotes: [SelectionQuote] { quoteDrafts["selection-check"] }
    func addComposerQuote(_ text: String, source: String) -> Bool {
        quoteDrafts.add(text, source: source, session: "selection-check")
    }
}

@MainActor final class Harness: NSObject, WKScriptMessageHandler, WKURLSchemeHandler {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let store = AppStore(), assistant = SelectionAssistant()
    let live = CommandLine.arguments.contains("--live")
    var view: WKWebView!, window: NSWindow!, started = false
    var actions = [[String:Any]](), errors = [String](), metrics = [String:Any]()
    var snapshot: [String:Any] = [:]
    func start() {
        store.currentModelID = CommandLine.arguments.first(where:{$0.hasPrefix("--model=")}).map{String($0.dropFirst(8))} ?? ""
        store.transcript.items = [.init(id:"selection-user",kind:.user,text:"解释缓存"),.init(id:"selection-answer",kind:.assistant,text:"HTTP 缓存会复用已经获取的响应，减少重复传输。\n\n它会根据缓存策略判断响应是否仍然有效。")]
        snapshot = ["sessionID":"selection-check","mode":"chat","busy":false,"dark":false,"textSize":16,"bottomInset":130,"items":store.transcript.items.map{["id":$0.id,"kind":$0.kind.rawValue,"text":$0.text]},"files":[:],"attachments":[:],"questions":[]]
        let config = WKWebViewConfiguration();config.websiteDataStore = .nonPersistent()
        config.setURLSchemeHandler(self,forURLScheme:"plaude-chat");config.userContentController.add(self,name:"chat")
        // Keep fixtures deterministic while the user works in another app.
        // Synthetic blur below still exercises the production dismissal handler.
        config.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('blur',e=>{if(e.target===window&&e.isTrusted)e.stopImmediatePropagation()},true);",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        config.userContentController.addUserScript(WKUserScript(source:"window.addEventListener('error',e=>window.webkit.messageHandlers.chat.postMessage({action:'qaError',value:e.error?.stack||e.message}));window.addEventListener('unhandledrejection',e=>window.webkit.messageHandlers.chat.postMessage({action:'qaError',value:String(e.reason?.stack||e.reason)}));",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        view = WKWebView(frame:NSRect(x:0,y:0,width:840,height:780),configuration:config)
        window = NSWindow(contentRect:view.frame,styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false);window.title="Plaude Selection Checks"
        window.contentView=view;window.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        view.load(URLRequest(url:URL(string:"plaude-chat://surface/index.html")!))
        DispatchQueue.main.asyncAfter(deadline:.now()+150){self.finish("Selection checks timed out")}
    }
    func userContentController(_ controller:WKUserContentController,didReceive message:WKScriptMessage) {
        guard let body=message.body as? [String:Any],let action=body["action"] as? String else{return}
        print("SelectionQA: \(action)");fflush(stdout)
        if action=="qaError" {errors.append(body["value"] as? String ?? "Unknown web error");return}
        if action=="ready",!started {started=true;Task{do{try await check()}catch{finish(String(describing:error))}};return}
        actions.append(body)
        if !live,action=="selectionAsk",body["question"] as? String == "举个例子" {
            Task {await pause(80);try? await shot("selection-mark-travel-webkit")}
        }
        if action=="selectionQuote"||action=="selectionContinue"||action=="selectionCancel"||live&&action=="selectionAsk" {
            assistant.handle(body,store:store,webView:view)
        } else if action=="selectionAsk",let id=body["requestID"] as? String {
            Task {
                try? await Task.sleep(nanoseconds:350_000_000)
                _ = try? await view.callAsyncJavaScript("window.plaudeSelectionUpdate?.(event)",arguments:["event":["requestID":id,"sequence":1,"state":"stream","text":"回归测试回答：缓存会复用先前的响应，"]],in:nil,contentWorld:.page)
                try? await Task.sleep(nanoseconds:450_000_000)
                _ = try? await view.callAsyncJavaScript("window.plaudeSelectionUpdate?.(event)",arguments:["event":["requestID":id,"sequence":2,"state":"done","text":"回归测试回答：缓存会复用先前的响应，减少网络传输。"]],in:nil,contentWorld:.page)
            }
        }
    }
    func js(_ code:String) async throws -> Any? {try await view.evaluateJavaScript(code)}
    func pause(_ ms:UInt64=200) async {try? await Task.sleep(nanoseconds:ms*1_000_000)}
    func wait(_ expression:String,seconds:Int=6) async throws {
        for _ in 0..<(seconds*10) {if (try await js("Boolean(\(expression))") as? Bool)==true{return};await pause(100)}
        throw NSError(domain:"SelectionQA",code:1,userInfo:[NSLocalizedDescriptionKey:"Timed out: "+expression])
    }
    func select() async throws {
        _ = try await js("(()=>{const n=document.querySelector('[data-session=selection-check] .assistant-turn .standard-markdown p').firstChild;const r=document.createRange();r.setStart(n,0);r.setEnd(n,7);const s=window.getSelection();s.removeAllRanges();s.addRange(r);document.dispatchEvent(new Event('selectionchange'));})()")
        try await wait("document.querySelector('#selection-assistant.selection-toolbar')")
        _ = try await js("if(document.querySelectorAll('#selection-assistant').length!==1||[...document.querySelectorAll('[data-selection-closing]')].some(n=>!n.inert))throw Error('Exiting card identity: '+JSON.stringify([...document.querySelectorAll('[data-selection-popup]')].map(n=>({id:n.id,closing:n.getAttribute('data-selection-closing'),inert:n.inert,attribute:n.hasAttribute('inert'),tag:n.tagName}))))")
    }
    func click(_ label:String) async throws {
        _ = try await view.callAsyncJavaScript("const button=[...document.querySelectorAll('#selection-assistant button')].find(b=>b.textContent.trim().endsWith(label)||b.getAttribute('aria-label')===label);if(!button)throw Error('Missing action '+label);button.click();",arguments:["label":label],in:nil,contentWorld:.page)
    }
    func shot(_ name:String) async throws {
        let config=WKSnapshotConfiguration()
        if name=="selection-live-card-detail",let r=try await js("(()=>{const r=document.querySelector('#selection-assistant').getBoundingClientRect();return {x:r.x,y:r.y,width:r.width,height:r.height}})()") as? [String:Double] {
            config.rect=NSRect(x:max(0,r["x"]!-16),y:max(0,r["y"]!-48),width:min(view.bounds.width,r["width"]!+32),height:min(view.bounds.height,r["height"]!+64))
        }
        let image=try await view.takeSnapshot(configuration:config)
        if let tiff=image.tiffRepresentation,let bitmap=NSBitmapImageRep(data:tiff),let data=bitmap.representation(using:.png,properties:[:]) {try data.write(to:root.appendingPathComponent("Artifacts/rea/"+name+".png"))}
    }
    func helperPIDs() -> [Int] {
        let process=Process(),pipe=Pipe()
        process.executableURL=URL(fileURLWithPath:"/usr/bin/pgrep")
        process.arguments=["-P",String(ProcessInfo.processInfo.processIdentifier),"-f","selection_query.py"]
        process.standardOutput=pipe;process.standardError=FileHandle.nullDevice
        do {try process.run();process.waitUntilExit();return String(data:pipe.fileHandleForReading.readDataToEndOfFile(),encoding:.utf8)?.split(separator:"\n").compactMap{Int($0)} ?? []} catch {return []}
    }
    func check() async throws {
        _ = try await view.callAsyncJavaScript("window.plaudeUpdate(snapshot)",arguments:["snapshot":snapshot],in:nil,contentWorld:.page)
        await pause(350)
        if !live {
            metrics["dragIntent"] = try await view.callAsyncJavaScript("""
            const prose=document.querySelector('[data-session=selection-check] .assistant-turn .standard-markdown p'),text=prose.firstChild;
            const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
            const select=(start,end)=>{const r=document.createRange();r.setStart(text,start);r.setEnd(text,end);const s=getSelection();s.removeAllRanges();s.addRange(r);document.dispatchEvent(new Event('selectionchange'));};
            const pointer=(target,type,id=1)=>target.dispatchEvent(new PointerEvent(type,{bubbles:true,button:0,pointerId:id}));
            const toolbar=()=>document.querySelector('#selection-assistant');
            select(0,7);await pause(250);if(!toolbar())throw Error('Initial accessibility/programmatic selection is unavailable');
            prose.dispatchEvent(new Event('dragenter',{bubbles:true}));document.dispatchEvent(new Event('selectionchange'));await pause(250);
            if(toolbar())throw Error('A file arriving from another app must dismiss old selected text without pointerdown');
            document.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',shiftKey:true,bubbles:true}));select(0,7);await pause(250);
            pointer(document.body,'pointerdown');pointer(document,'pointerup');await pause(250);
            if(toolbar())throw Error('Dragging outside prose rediscovered the old text selection');
            pointer(prose,'pointerdown',2);select(1,9);pointer(document,'pointerup',2);await pause(250);
            if(!toolbar())throw Error('A real new range in the selected prose must show its toolbar');
            pointer(prose,'pointerdown',3);prose.dispatchEvent(new Event('dragstart',{bubbles:true}));pointer(document,'pointerup',3);document.dispatchEvent(new Event('selectionchange'));await pause(250);
            if(toolbar())throw Error('Native text/link/image drag must not become text selection');
            pointer(prose,'pointerdown',4);select(2,10);pointer(document,'pointercancel',4);pointer(document,'pointerup',4);await pause(250);
            if(toolbar())throw Error('A cancelled pointer revived the selection toolbar');
            document.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',shiftKey:true,bubbles:true}));select(2,11);await pause(250);
            if(!toolbar())throw Error('Keyboard selection must work after a drag was cancelled');
            document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}));getSelection().removeAllRanges();document.dispatchEvent(new Event('selectionchange'));await pause(100);
            return {incomingDragRejected:true,outsideProseDragRejected:true,newTextRangeAccepted:true,nativeDragRejected:true,cancelledPointerRejected:true,keyboardSelectionRestored:true};
            """,arguments:[:],in:nil,contentWorld:.page)
        }
        try await select()
        guard !actions.contains(where:{$0["action"] as? String == "selectionAsk"}) else{throw RPCError("Selecting must not start a model call")}
        await pause(250);try await shot("selection-toolbar-webkit")
        try await click("引用");try await wait("!document.querySelector('#selection-assistant')")
        guard store.quotes.first?.text == "HTTP 缓存",store.draft == "保留已有草稿" else{throw RPCError("Quote bridge must preserve selected text and existing draft")}
        metrics["quote"] = ["text":store.quotes.first!.text,"draft":store.draft]
        try await select()
        _ = try await js("window.qaSelectionEvents=[];window.qaReceiveSelection=window.plaudeSelectionUpdate;window.plaudeSelectionUpdate=event=>{window.qaSelectionEvents.push(event);window.qaReceiveSelection(event)};void 0")
        await pause(400)
        metrics["toolbarWidth"] = try await js("document.querySelector('#selection-assistant').getBoundingClientRect().width")
        try await click("解释")
        metrics["expandFrames"] = try await view.callAsyncJavaScript("""
        const frames=[],start=performance.now();
        while(performance.now()-start<300){await new Promise(requestAnimationFrame);const n=document.querySelector('#selection-assistant');if(n){const r=n.getBoundingClientRect();frames.push({ms:performance.now()-start,width:r.width,height:r.height,opacity:getComputedStyle(n).opacity});}}
        if(!frames.some(f=>f.width>260&&f.width<382))throw Error('Toolbar must expand continuously into the reading card');
        return frames;
        """,arguments:[:],in:nil,contentWorld:.page)
        try await wait("document.querySelector('.selection-card-answer')?.getAttribute('aria-busy')==='false'",seconds:live ? 110:6)
        let answer=try await js("document.querySelector('.selection-answer-markdown')?.textContent") as? String ?? ""
        guard !answer.isEmpty else {throw RPCError("No actual answer: \(try await js("document.querySelector('#selection-assistant')?.textContent") ?? "")")}
        metrics["answer"]=answer;metrics["liveModel"]=live;metrics["modelChoice"]=store.currentModelID
        await pause(250)
        metrics["componentStyles"] = try await js("JSON.stringify((()=>{const n=document.querySelector('#selection-assistant'),s=getComputedStyle(n),t=document.querySelector('.selection-card-form textarea'),p=document.querySelector('.selection-answer-markdown p');return{cds:n.dataset.cds,textarea:t.dataset.cds,background:s.backgroundColor,shadow:s.boxShadow,radius:s.borderRadius,font:getComputedStyle(p).fontFamily,size:getComputedStyle(p).fontSize,lineHeight:getComputedStyle(p).lineHeight,inputOutline:getComputedStyle(t).outlineStyle}})())")
        _ = try await js("if(document.querySelector('#selection-assistant').dataset.cds!=='Popover'||document.querySelector('.selection-card-form textarea').dataset.cds!=='TextArea'||getComputedStyle(document.querySelector('.selection-card-form textarea')).outlineStyle==='auto')throw Error('Original CDS controls must own the card and input')")
        try await shot(live ? "selection-live-light-webkit":"selection-card-light-webkit")
        if !live {
            metrics["windowGeometry"] = try await view.callAsyncJavaScript("""
            const card=()=>document.querySelector('#selection-assistant'),initial=card(),input=document.querySelector('.selection-card-form textarea');
            const frame=()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
            const drag=async(target,dx,dy)=>{const r=target.getBoundingClientRect(),x=r.x+r.width/2,y=r.y+r.height/2;
              target.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,button:0,pointerId:17,clientX:x,clientY:y}));
              document.dispatchEvent(new PointerEvent('pointermove',{bubbles:true,cancelable:true,pointerId:17,clientX:x+dx,clientY:y+dy}));
              document.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerId:17,clientX:x+dx,clientY:y+dy}));await frame();};
            // Continuous traversal, including the two collision boundaries that
            // a single left/up endpoint did not cover.
            window.qaEdgeFrames=[];
            window.qaTraverseEdges=async()=>{
              const clamp=(n,a,b)=>Math.min(Math.max(n,a),b),target=document.querySelector('.selection-card-drag');
              for(const [dx,dy] of [[900,0],[0,900],[-900,0],[0,-900],[900,900],[-900,-900]]){
                const origin=card().getBoundingClientRect(),h=target.getBoundingClientRect(),x=h.x+20,y=h.y+12;
                target.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,button:0,pointerId:29,clientX:x,clientY:y}));await frame();
                for(let step=1;step<=16;step++){
                  document.dispatchEvent(new PointerEvent('pointermove',{bubbles:true,cancelable:true,pointerId:29,clientX:x+dx*step/16,clientY:y+dy*step/16}));await frame();
                  const r=card().getBoundingClientRect(),ex=clamp(origin.x+dx*step/16,12,innerWidth-12-origin.width),ey=clamp(origin.y+dy*step/16,12,innerHeight-142-origin.height);
                  window.qaEdgeFrames.push({x:r.x,y:r.y,width:r.width,height:r.height,expectedX:ex,expectedY:ey});
                  if(Math.abs(r.x-ex)>1||Math.abs(r.y-ey)>1||Math.abs(r.width-origin.width)>1||Math.abs(r.height-origin.height)>1)throw Error('Manual drag jumps at boundary: '+JSON.stringify(window.qaEdgeFrames.at(-1)));
                }
                document.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerId:29}));await frame();
              }
              return window.qaEdgeFrames;
            };
            await window.qaTraverseEdges();
            await frame();const original=card().getBoundingClientRect();
            await drag(document.querySelector('.selection-card-drag'),24-original.x,24-original.y);
            const moved=card().getBoundingClientRect();if(Math.abs(moved.x-24)>1||Math.abs(moved.y-24)>1)throw Error('Header drag must move the real CDS card: '+JSON.stringify(moved.toJSON()));
            await drag(document.querySelector('[data-resize-edge=se]'),140,160);
            const larger=card().getBoundingClientRect();if(larger.width<moved.width+130||larger.height<moved.height+100)throw Error('Corner must resize both dimensions: '+JSON.stringify([moved.toJSON(),larger.toJSON()]));
            await drag(document.querySelector('[data-resize-edge=nw]'),24,16);
            const inset=card().getBoundingClientRect();if(Math.abs(inset.right-larger.right)>1||Math.abs(inset.bottom-larger.bottom)>1||inset.width>=larger.width)throw Error('Opposite corner must remain anchored');
            document.querySelector('.selection-card-drag').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true}));await frame();
            const keyboard=card().getBoundingClientRect();if(Math.abs(keyboard.x-inset.x-16)>1)throw Error('Keyboard move must work');
            document.querySelector('[data-resize-edge=se]').dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowUp',bubbles:true}));await frame();
            const smaller=card().getBoundingClientRect();if(Math.abs(smaller.height-inset.height+16)>1)throw Error('Keyboard resizing must work');
            if(card()!==initial||document.querySelector('.selection-card-form textarea')!==input||document.querySelector('.selection-answer-markdown')?.textContent.length===0)throw Error('Moving/resizing must preserve controls and answer');
            window.qaResetSelectionSize=()=>document.querySelector('.selection-card-header').dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));
            return {edgeFrames:window.qaEdgeFrames,original:original.toJSON(),moved:moved.toJSON(),larger:larger.toJSON(),inset:inset.toJSON(),keyboard:keyboard.toJSON(),smaller:smaller.toJSON()};
            """,arguments:[:],in:nil,contentWorld:.page)
            try await shot("selection-card-resized-webkit")
            window.setContentSize(NSSize(width:360,height:430));view.frame=NSRect(x:0,y:0,width:360,height:430)
            await pause(150)
            metrics["manualSizeShortViewport"] = try await js("(()=>{const n=document.querySelector('#selection-assistant'),r=n.getBoundingClientRect(),input=n.querySelector('textarea').getBoundingClientRect(),close=n.querySelector('[aria-label=关闭选文卡片]').getBoundingClientRect();if(r.left<11||r.top<11||r.right>innerWidth-11||r.bottom>innerHeight-141||input.bottom>r.bottom||close.top<r.top)throw Error('Manual size must fit the short viewport with usable controls');return r.toJSON();})()")
            try await shot("selection-card-short-webkit")
            window.setContentSize(NSSize(width:840,height:780));view.frame=NSRect(x:0,y:0,width:840,height:780)
            await pause(100)
            _ = try await js("window.qaResetSelectionSize()")
            await pause(100)
            _ = try await js("if(Math.abs(document.querySelector('#selection-assistant').getBoundingClientRect().width-384)>1||document.querySelector('#selection-assistant').hasAttribute('data-manual-size'))throw Error('Double-click must restore content sizing')")
            metrics["bottomRightGrowthFrames"] = try await view.callAsyncJavaScript("""
            const node=document.querySelector('#selection-assistant'),target=node.querySelector('.selection-card-drag'),r=node.getBoundingClientRect(),h=target.getBoundingClientRect();
            target.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,button:0,pointerId:31,clientX:h.x+20,clientY:h.y+12}));
            document.dispatchEvent(new PointerEvent('pointermove',{bubbles:true,cancelable:true,pointerId:31,clientX:h.x+1200,clientY:h.y+1200}));
            document.dispatchEvent(new PointerEvent('pointerup',{bubbles:true,pointerId:31}));
            const frames=[],input=node.querySelector('textarea'),start=performance.now();let changed=false;
            while(performance.now()-start<450){await new Promise(requestAnimationFrame);
              if(!changed&&performance.now()-start>60){Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(input,'多行草稿\\n第二行\\n第三行\\n第四行\\n第五行');input.dispatchEvent(new Event('input',{bubbles:true}));changed=true;}
              const box=node.getBoundingClientRect();frames.push(box.toJSON());
              if(Math.abs(box.right-(innerWidth-12))>1||box.bottom>innerHeight-141||box.top<11||box.height<r.height-1)throw Error('Bottom/right layout feedback during content growth: '+JSON.stringify(box.toJSON()));
            }
            Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(input,'');input.dispatchEvent(new Event('input',{bubbles:true}));return frames;
            """,arguments:[:],in:nil,contentWorld:.page)

        }
        if live {
            try await shot("selection-live-card-detail")
            let firstRaw=try await js("window.qaSelectionEvents.at(-1).text") as? String ?? ""
            _ = try await js("(()=>{const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'再用一句话总结');t.dispatchEvent(new Event('input',{bubbles:true}));})()")
            await pause(30);try await click("发送提问")
            try await wait("document.querySelector('.selection-card-answer')?.getAttribute('aria-busy')==='false'",seconds:110)
            let finalRaw=try await js("window.qaSelectionEvents.at(-1).text") as? String ?? ""
            guard !firstRaw.isEmpty,!finalRaw.isEmpty,let follow=actions.last(where:{$0["action"] as? String == "selectionAsk"}),let history=follow["history"] as? [[String:String]],history.last?["content"]==firstRaw else{throw RPCError("Live follow-up must retain exact model context")}
            metrics["followUpAnswer"]=finalRaw;metrics["followUpHistory"]=history
            try await click("继续对话");try await wait("!document.querySelector('#selection-assistant')")
            guard store.quotes.count==2,store.quotes.last?.text.contains(firstRaw)==true,store.quotes.last?.text.contains(finalRaw)==true else{throw RPCError("Continue must carry the actual complete exchange back to the composer")}
            metrics["continueQuote"]=store.quotes.last?.text
            try await select();try await click("解释");await pause(100)
            let running=helperPIDs()
            guard !running.isEmpty else{throw RPCError("Live request must start a real helper process")}
            try await click("停止生成");await pause(400)
            guard helperPIDs().isEmpty else{throw RPCError("Stopping must terminate the actual helper")}
            metrics["cancelledHelperPIDs"]=running
            try await click("关闭选文卡片")
        } else {
            _ = try await js("window.qaCardMark=document.querySelector('[data-selection-mark]');if(!window.qaCardMark||window.qaCardMark.dataset.selectionMark!=='header')throw Error('Completed card must keep its one mark in the header')")
            _ = try await js("const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'举个例子');t.dispatchEvent(new Event('input',{bubbles:true}));void 0")
            await pause(30);try await click("发送提问")
            metrics["markToAnswerFrames"] = try await view.callAsyncJavaScript("""
            const frames=[],start=performance.now();
            while(performance.now()-start<430){await new Promise(requestAnimationFrame);const n=document.querySelector('[data-selection-mark]'),h=document.querySelector('.selection-card-header .selection-mark-slot'),t=document.querySelector('.selection-pending .selection-mark-slot');if(!n||n!==window.qaCardMark||document.querySelectorAll('#selection-assistant .turn-spark').length!==1)throw Error('The same single mark must travel, without a duplicate');frames.push({ms:performance.now()-start,y:n.getBoundingClientRect().y,header:h.getBoundingClientRect().y,tail:t.getBoundingClientRect().y});}
            if(!frames.some(f=>f.y>f.header+2&&f.y<f.tail-2)||Math.abs(frames.at(-1).y-frames.at(-1).tail)>1)throw Error('Thinking mark must move smoothly to the answer tail: '+JSON.stringify([frames[0],frames[4],frames.at(-1)]));return frames;
            """,arguments:[:],in:nil,contentWorld:.page)
            guard let follow=actions.last(where:{$0["action"] as? String == "selectionAsk"}),let history=follow["history"] as? [[String:Any]],history.count==2 else{throw RPCError("Follow-up must retain the actual previous exchange")}
            try await wait("document.querySelector('.selection-card-answer')?.getAttribute('aria-busy')==='false'")
            metrics["markToHeaderFrames"] = try await view.callAsyncJavaScript("""
            const frames=[],start=performance.now();
            while(performance.now()-start<400){await new Promise(requestAnimationFrame);const n=document.querySelector('[data-selection-mark]'),h=document.querySelector('.selection-card-header .selection-mark-slot');if(n!==window.qaCardMark||document.querySelectorAll('#selection-assistant .turn-spark').length!==1)throw Error('Completion must return the same single mark');frames.push({ms:performance.now()-start,y:n.getBoundingClientRect().y,header:h.getBoundingClientRect().y});}
            if(!frames.some(f=>f.y>f.header+2)||Math.abs(frames.at(-1).y-frames.at(-1).header)>1)throw Error('Completed mark must travel back to the header');return frames;
            """,arguments:[:],in:nil,contentWorld:.page)
            _ = try await js("(()=>{const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'停止检查');t.dispatchEvent(new Event('input',{bubbles:true}));})()")
            await pause(30);try await click("发送提问");await pause(50)
            try await click("停止生成");await pause(350)
            guard actions.contains(where:{$0["action"] as? String == "selectionCancel"}) else{throw RPCError("Stop must invoke native cancellation")}
            _ = try await js("if(document.querySelector('.selection-answer-markdown'))throw Error('Cancelled reply must not resurrect from a late callback')")
            metrics["followUpHistory"]=history
            try await click("关闭选文卡片")
            try await select();try await click("提问")
            _ = try await js("(()=>{window.qaResizingCard=document.querySelector('#selection-assistant');const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'缩放时继续生成');t.dispatchEvent(new Event('input',{bubbles:true}));})()")
            await pause(30);try await click("发送提问");await pause(30)
            let cancellations=actions.filter{$0["action"] as? String == "selectionCancel"}.count
            _ = try await js("(()=>{const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'未发送的草稿');t.dispatchEvent(new Event('input',{bubbles:true}));})()")
            window.setContentSize(NSSize(width:420,height:600));view.frame=NSRect(x:0,y:0,width:420,height:600)
            snapshot["dark"]=true
            _ = try await view.callAsyncJavaScript("window.plaudeUpdate(snapshot)",arguments:["snapshot":snapshot],in:nil,contentWorld:.page)
            await pause(200)
            _ = try await js("if(document.querySelector('#selection-assistant')!==window.qaResizingCard||document.querySelector('.selection-card-form textarea').value!=='未发送的草稿')throw Error('Viewport resizing must preserve the existing card and draft')")
            guard actions.filter({$0["action"] as? String == "selectionCancel"}).count==cancellations else{throw RPCError("Window resizing cancelled the live selection request")}
            try await wait("document.querySelector('.selection-card-answer')?.getAttribute('aria-busy')==='false'")
            metrics["narrowDark"] = try await js("JSON.stringify({rect:document.querySelector('#selection-assistant').getBoundingClientRect().toJSON(),height:innerHeight,width:innerWidth,bg:getComputedStyle(document.querySelector('#selection-assistant')).backgroundColor})")
            _ = try await js("const r=document.querySelector('#selection-assistant').getBoundingClientRect();if(r.left<0||r.right>innerWidth||r.bottom>innerHeight-130)throw Error('Card must avoid native composer and viewport edges')")
            try await shot("selection-card-narrow-dark-webkit")
            metrics["exitFrames"] = try await view.callAsyncJavaScript("""
            const closing=document.querySelector('#selection-assistant');window.dispatchEvent(new Event('blur'));const frames=[],start=performance.now();
            while(performance.now()-start<300){await new Promise(requestAnimationFrame);const n=closing?.isConnected?closing:null;frames.push({ms:performance.now()-start,opacity:n?Number(getComputedStyle(n).opacity):0,present:Boolean(n)});}
            if(!frames.some(f=>f.opacity>0.02&&f.opacity<0.98)||frames.at(-1).present)throw Error('Dismissal must fade out before removing the popover');return frames;
            """,arguments:[:],in:nil,contentWorld:.page)
            try await wait("!document.querySelector('#selection-assistant')")
            try await select();try await click("提问")
            let sent=actions.filter{$0["action"] as? String == "selectionAsk"}.count
            _ = try await js("document.querySelector('.selection-card-form textarea').dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',isComposing:true,bubbles:true}))")
            await pause(100)
            guard actions.filter({$0["action"] as? String == "selectionAsk"}).count==sent else{throw RPCError("IME confirmation must not send a question")}
            _ = try await js("document.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true}))")
            await pause(200);try await wait("!document.querySelector('#selection-assistant')")
            snapshot["reducedMotion"]=true
            _ = try await view.callAsyncJavaScript("window.plaudeUpdate(snapshot)",arguments:["snapshot":snapshot],in:nil,contentWorld:.page)
            await pause(100)
            try await select();try await click("提问")
            metrics["reducedMotion"] = try await view.callAsyncJavaScript("""
            const widths=[];for(let i=0;i<8;i++){await new Promise(requestAnimationFrame);widths.push(document.querySelector('#selection-assistant').getBoundingClientRect().width);}
            if(widths.some(w=>Math.abs(w-384)>0.5))throw Error('Reduced motion must use the final size immediately');return widths;
            """,arguments:[:],in:nil,contentWorld:.page)
            _ = try await js("(()=>{const t=document.querySelector('.selection-card-form textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'减少动态效果检查');t.dispatchEvent(new Event('input',{bubbles:true}));})()")
            await pause(30);try await click("发送提问");await pause(60)
            _ = try await js("(()=>{const m=document.querySelector('[data-selection-mark]'),t=document.querySelector('.selection-pending .selection-mark-slot');if(!m||m.dataset.selectionMark!=='answer'||Math.abs(m.getBoundingClientRect().y-t.getBoundingClientRect().y)>.5||document.querySelector('#selection-assistant .animated-spark'))throw Error('Reduced motion mark must move directly to the tail without sprite animation')})()")
            _ = try await view.callAsyncJavaScript("window.plaudeUpdate({...snapshot,sessionID:'other-conversation',items:[]})",arguments:["snapshot":snapshot],in:nil,contentWorld:.page)
            try await wait("!document.querySelector('#selection-assistant')")
        }
        let encoded=SelectionQuote.prompt("请解释",quotes:[.init(text:"HTTP 缓存\n  code",source:"助手回复")])
        guard encoded == "> HTTP 缓存\n>   code\n\n请解释" else {throw RPCError("Quote serialization changed source indentation")}
        metrics["serializedQuote"]=encoded
        finish(nil)
    }
    func finish(_ error:String?) {
        assistant.cancel();if let error{errors.append(error)}
        metrics["errors"]=errors;metrics["actions"]=actions
        let file=live ? "selection-live-webkit-validation.json":"selection-webkit-validation.json"
        if let data=try? JSONSerialization.data(withJSONObject:metrics,options:[.prettyPrinted,.sortedKeys]) {try? data.write(to:root.appendingPathComponent("Artifacts/rea/"+file))}
        print("Selection checks \(live ? "LIVE" : "UI"): \(errors.isEmpty ? "completed" : "FAILED") \(errors)");exit(errors.isEmpty ? 0:1)
    }
    func webView(_ view:WKWebView,start task:WKURLSchemeTask) {
        guard let url=task.request.url else{return}
        let base=root.appendingPathComponent(url.host=="surface" ? ".build/ChatSurface":".build/ChatReference")
        let file=base.appendingPathComponent(url.path).standardizedFileURL
        guard file.path.hasPrefix(base.path+"/"),let data=try? Data(contentsOf:file) else{task.didFailWithError(URLError(.fileDoesNotExist));return}
        let mime=["html":"text/html","js":"text/javascript","mjs":"text/javascript","css":"text/css","woff2":"font/woff2","woff":"font/woff","png":"image/png","svg":"image/svg+xml"][file.pathExtension] ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":mime,"Access-Control-Allow-Origin":"*"])!);task.didReceive(data);task.didFinish()
    }
    func webView(_ view:WKWebView,stop task:WKURLSchemeTask){}
}
let application=NSApplication.shared
application.setActivationPolicy(.accessory)
MainActor.assumeIsolated{let harness=Harness();harness.start();application.run()}

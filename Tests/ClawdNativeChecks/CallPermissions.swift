import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class PermissionMicrophone:DictationSession {
    var onPartial:((String)->Void)?;var onError:((String)->Void)?;var onStatus:((String)->Void)?;var onLevel:((Float)->Void)?
    var onUtterance:((String)->Void)?;var onSpeechStart:(()->Void)?;var onEndpoint:(()->Void)?
    func configureForCall() {};func start() { onStatus?("正在听写…") }
    func finish() async->String { "" };func cancel() {}
}

@main struct CallPermissionChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true,forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run();app.terminate(nil) } catch { fputs("FAIL: \(error)\n",stderr);exit(1) }
        };app.run()
    }
    @MainActor static func run() async throws {
        NSApp.activate(ignoringOtherApps:true)
        let folder=URL(fileURLWithPath:#filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Artifacts/call-permissions-transcript-20261026")
        let review=CommandLine.arguments.contains("--review") || Bundle.main.object(forInfoDictionaryKey:"QAReview") as? Bool == true
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        let suite="plaude.call-permissions."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
        let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
        defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:index) }
        let prefs=InterfacePreferences(defaults:defaults);prefs.clawdVoice=false;prefs.clawdSounds=false;prefs.clawdCallTopics=false;prefs.motion="reduced"
        var held:CheckedContinuation<JSON,Error>?,lifetime="",jobs:[JSON]=[],attempts=0,fail=true,sent:[String]=[]
        let transport=ClawdSessionTransport(request:{ method,params,_ in
            if method == "session/new" { return .object(["sessionId":.string("permission-call")]) }
            if method == "_plaude/companion" { precondition(params["medium"]?.string == "text" || params["medium"]?.string == "voice");return .object([:]) }
            if method == "session/load" { return .null }
            return try await withCheckedThrowingContinuation { held=$0 }
        },notify:{_,_ in let pending=held;held=nil;pending?.resume(returning:.object(["stopReason":.string("cancelled")])) },bridge:{ method,_,fields in
            if method == "begin" { lifetime=fields["callLifetime"]?.string ?? "" }
            return method == "call_tasks" ? .array(jobs):.null
        })
        let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index,companionTransport:transport,permissionReply:{id,option in
            attempts += 1
            if fail { throw RPCError("连接暂时中断，请重试。") }
            sent.append(id.string+":"+(option ?? "cancel"))
        })
        store.isConnected=true;store.sessionID="main";store.draft="主窗口草稿"
        let call=ClawdCallController(store:store,preferences:prefs,voice:VoiceInput(requestMicrophone:{true},makeSession:{PermissionMicrophone()}))
        let presentation=ClawdCallIslandPresentation(),surface=ClawdCallWindow(controller:call,presentation:presentation,frameAutosaveName:suite,observeGlobalClicks:{_ in nil})
        defer { call.end();surface.close() }
        func wait(_ name:String,_ condition:()->Bool) async throws {
            for _ in 0..<500 { if condition() { return };try await Task.sleep(for:.milliseconds(20)) }
            if name == "owned worker only" {
                print("Permission ownership diagnostic",call.session ?? "nil",call.lifetime,lifetime,
                    call.pendingPermissions.map { $0.session },String(describing:presentation.mode),String(describing:presentation.tray),presentation.permissionCollapsed,
                    call.tasks.items.map { [$0.sessionID,$0.parentID,$0.callLifetime] })
            }
            throw RPCError("Timeout: "+name)
        }
        func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
        func nodes(_ object:Any)->[NSObject] {
            guard let node=object as? NSObject else { return [] }
            let children=(node.responds(to:NSSelectorFromString("accessibilityChildren")) ? node.value(forKey:"accessibilityChildren"):node.accessibilityAttributeValue(.children)) as? [Any]
            return [node]+(children ?? []).flatMap(nodes)
        }
        func node(_ id:String)->NSObject? { ([surface.window!]+(surface.window!.childWindows ?? [])).flatMap(nodes).first { $0.responds(to:NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey:"accessibilityIdentifier") as? String == id } }
        func ready() async throws->WKWebView {
            for _ in 0..<400 {
                let roots=([surface.window!]+(surface.window!.childWindows ?? [])).compactMap(\.contentView)
                for root in roots {
                    for web in webs(root) where (try? await web.evaluateJavaScript("!!Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0&&getComputedStyle(n).position==='relative')&&document.fonts.status==='loaded'")) as? Bool == true { return web }
                }
                try await Task.sleep(for:.milliseconds(20))
            }
            var diagnostic:[[String:Any]]=[]
            for web in surface.window?.contentView.map(webs) ?? [] {
                diagnostic.append(["url":web.url?.absoluteString ?? "none","frame":NSStringFromRect(web.frame),"hidden":web.isHidden,"document":(try? await web.evaluateJavaScript("({ready:document.readyState,fonts:document.fonts.status,styles:[...document.styleSheets].map(s=>({href:s.href,disabled:s.disabled,rules:(()=>{try{return s.cssRules.length}catch(e){return e.message}})()})),head:document.head.innerHTML,buttons:[...document.querySelectorAll('button')].map(b=>({text:b.textContent,popover:b.getAttribute('aria-haspopup'),position:getComputedStyle(b).position,rect:b.getBoundingClientRect().toJSON()})),html:document.body.innerHTML.slice(0,10000)})")) ?? "unavailable"])
            }
            try JSONSerialization.data(withJSONObject:diagnostic,options:[.prettyPrinted]).write(to:folder.appendingPathComponent("approval-mount-failure.json"))
            throw RPCError("Original ApprovalDecisions did not mount inside the call")
        }
        func menuReady() async throws->WKWebView {
            for _ in 0..<400 {
                if let root=NSApp.windows.first(where:{$0.isVisible && $0.identifier?.rawValue == "PlaudeReferencePermissionMenu"})?.contentView {
                    for web in webs(root) where (try? await web.evaluateJavaScript("document.querySelectorAll('[role=menuitem]').length>=3")) as? Bool == true { return web }
                }
                try await Task.sleep(for:.milliseconds(20))
            }
            var diagnostic:[[String:Any]]=[]
            for window in NSApp.windows where window.identifier?.rawValue == "PlaudeReferencePermissionMenu" {
                for web in window.contentView.map(webs) ?? [] {
                    diagnostic.append(["visible":window.isVisible,"frame":NSStringFromRect(window.frame),"url":web.url?.absoluteString ?? "none","hidden":web.isHidden,"document":(try? await web.evaluateJavaScript("({ready:document.readyState,html:document.body.innerHTML.slice(0,8000)})")) ?? "unavailable"])
                }
            }
            try JSONSerialization.data(withJSONObject:diagnostic,options:[.prettyPrinted]).write(to:folder.appendingPathComponent("detached-menu-failure.json"))
            throw RPCError("Detached menu did not mount; request=\(store.referenceMenu?.label ?? "none"), windows=\(NSApp.windows.map{$0.identifier?.rawValue ?? ""}), error=\(store.error ?? "none")")
        }
        func inject(_ session:String,_ rpc:String) {
            let options=[("opaque-deny","拒绝","reject_once"),("opaque-session","本次会话允许","allow_session"),("opaque-always","始终允许","allow_always"),("opaque-never","始终拒绝","reject_always"),("opaque-once","允许一次","allow_once")]
            store.client.onPermission?(.string(rpc),.object(["sessionId":.string(session),"toolCall":.object(["kind":.string("execute"),"rawInput":.object(["command":.string("computer_use: key 'cmd+a' [FOREGROUND — briefly raises the window / changes focus]")])]),"options":.array(options.map{.object(["optionId":.string($0.0),"name":.string($0.1),"kind":.string($0.2)])})]))
        }
        func screenshot(_ name:String,_ web:WKWebView) async throws {
            let image=try await web.takeSnapshot(configuration:nil)
            let bitmap=NSBitmapImageRep(data:image.tiffRepresentation!)!
            try bitmap.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+"-original-card.png"))
            let view=surface.window!.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let native=view.bitmapImageRepForCachingDisplay(in:view.bounds)!;view.cacheDisplay(in:view.bounds,to:native)
            try native.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+"-native.png"))
        }
        call.start();surface.show()
        try await wait("greeting",{held != nil && !lifetime.isEmpty})
        inject("main","rpc-main")
        try await Task.sleep(for:.milliseconds(100))
        precondition(call.pendingPermissions.isEmpty,"An unrelated main-window approval entered the phone")
        inject("permission-call","rpc-call")
        try await wait("call approval",{call.pendingPermissions.count == 1})
        let request=call.pendingPermissions[0].request
        surface.window!.setFrame(CGRect(x:150,y:120,width:360,height:420),display:true)
        var web=try await ready()
        try await Task.sleep(for:.milliseconds(550))
        let styleReport=try await web.evaluateJavaScript("JSON.stringify({sheets:Array.from(document.styleSheets).map(s=>({href:s.href,rules:(()=>{try{return s.cssRules.length}catch(e){return e.message}})()})),buttons:Array.from(document.querySelectorAll('button')).map(b=>({html:b.outerHTML,display:getComputedStyle(b).display,background:getComputedStyle(b).backgroundColor})),root:document.querySelector('.cds-root').outerHTML.slice(0,500)})") as! String
        try Data(styleReport.utf8).write(to:folder.appendingPathComponent("integrated-card-styles.json"))
        let geometry=try await web.evaluateJavaScript("(()=>{const a=document.querySelector('[data-approval-primary]').closest('button'),b=document.querySelector('button[aria-haspopup=menu]'),c=document.querySelector('[data-testid=permission-opaque-deny]'),t=document.querySelector('.call-approval-title'),r=a.getBoundingClientRect(),s=b.getBoundingClientRect(),d=c.getBoundingClientRect(),h=t.getBoundingClientRect();return {primary:{x:r.x,y:r.y,width:r.width,height:r.height,radius:getComputedStyle(a).borderTopRightRadius},arrow:{x:s.x,y:s.y,width:s.width,height:s.height,radius:getComputedStyle(b).borderTopLeftRadius},denyY:d.top,titleY:h.top+h.height/2,gap:s.left-r.right,joined:Math.abs(s.left-r.right)<=1&&Math.abs(s.top-r.top)<1&&Math.abs(s.height-r.height)<1&&getComputedStyle(a).borderTopRightRadius==='0px'&&getComputedStyle(b).borderTopLeftRadius==='0px',singleRow:Math.abs(d.top-r.top)<1&&Math.abs(h.top+h.height/2-r.top-r.height/2)<1,height:document.querySelector('.decision-permission-call').scrollHeight}})()") as! [String:Any]
        try JSONSerialization.data(withJSONObject:geometry,options:.prettyPrinted).write(to:folder.appendingPathComponent("integrated-card-geometry.json"))
        precondition(geometry["joined"] as? Bool == true && geometry["singleRow"] as? Bool == true && (geometry["height"] as? Int ?? 1000)<50,"The phone approval is not one compact row with a truly joined split button")
        try await screenshot("full-light",web)
        let compact=try await web.evaluateJavaScript("document.querySelectorAll('pre').length===0 && !document.body.textContent.includes('computer_use:') && document.querySelector('.call-approval-title').getBoundingClientRect().height<=20") as! Bool
        precondition(compact && web.bounds.height<80,"Phone approval still renders raw instructions or an oversized title")
        precondition(node("clawd.call.approval") == nil,"An expanded approval kept a permanent shield")
        precondition((node("clawd.call.permission.collapse") as AnyObject?)?.accessibilityPerformPress?() == true)
        try await wait("collapsed shield",{node("clawd.call.approval") != nil && presentation.permissionCollapsed})
        precondition((node("clawd.call.approval") as AnyObject?)?.accessibilityPerformPress?() == true)
        web=try await ready();try await Task.sleep(for:.milliseconds(550))
        if review { try await Task.sleep(for:.seconds(20)) }
        let buttons=try await web.evaluateJavaScript("document.querySelectorAll('[data-approval-allow] button').length") as! Int
        precondition(buttons == 2 && request.params["options"].array.count == 5,"The compact split action lost a backend option")
        let overflow=try await web.evaluateJavaScript("document.documentElement.scrollWidth>innerWidth+1") as! Bool
        precondition(!overflow,"Approval buttons overflow the call horizontally")
        _=try await web.evaluateJavaScript("Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0).closest('button').click();Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0).closest('button').click();void 0")
        try await Task.sleep(for:.milliseconds(180))
        if attempts == 0 {
            _=try await web.evaluateJavaScript("Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0).scrollIntoView({block:'nearest'});Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0).closest('button').click();void 0")
        }
        try await wait("single failed send",{attempts>0})
        precondition(attempts == 1,"Original in-flight guard sent the same choice twice")
        try await Task.sleep(for:.milliseconds(180))
        let visibleError=try await web.evaluateJavaScript("document.querySelector('[role=alert]')?.textContent || ''") as! String
        precondition(visibleError.contains("重试") && store.error == nil && call.pendingPermissions.first?.id == request.id && sent.isEmpty)
        try await screenshot("full-error",web)
        fail=false
        _=try await web.evaluateJavaScript("Array.from(document.querySelectorAll('[data-approval-allow] button')).find(n=>n.getAttribute('aria-haspopup')!=='menu'&&n.getBoundingClientRect().width>0&&n.getBoundingClientRect().height>0).closest('button').click();void 0")
        try await wait("accepted",{call.pendingPermissions.isEmpty})
        precondition(sent == ["rpc-call:opaque-once"])
        precondition(!store.resolveFromCompanion(session:"permission-call",requestID:request.id,optionID:"opaque-once"),"Stale response sent twice")
        func job(_ id:String,_ owner:String)->JSON { .object(["id":.string(id),"parentID":.string("permission-call"),"callLifetime":.string(owner),"sessionID":.string(id),"inputID":.string("input"),"admissionID":.string("admission"),"title":.string("整理群聊草稿："+String(repeating:"一段不会撑高确认区的长任务名称",count:6)),"workspace":.string(PiRuntime.workspace.path),"status":.string("waiting")]) }
        jobs=[job("current-worker",lifetime),job("old-worker","old-lifetime")]
        await call.tasks.refresh()
        try await wait("workers observed",{call.tasks.items.count == 2})
        presentation.sharingChanged(true)
        inject("old-worker","rpc-old");inject("current-worker","rpc-worker")
        try await wait("owned worker only",{call.pendingPermissions.count == 1 && call.pendingPermissions[0].session == "current-worker" && presentation.tray == .approval})
        let worker=call.pendingPermissions[0].request
        var island=try await ready()
        try await Task.sleep(for:.milliseconds(550))
        try await screenshot("island-light",island)
        precondition((presentation.measuredTrayHeight ?? 1000)<70,"Permission controls dominate the shared-screen island")
        let oneLine=try await island.evaluateJavaScript("document.querySelector('.call-approval-title').getBoundingClientRect().height<=20") as! Bool
        precondition(oneLine,"A long task title enlarged the island permission card")
        let briefOnly=try await island.evaluateJavaScript("!document.body.textContent.includes('整理群聊草稿')") as? Bool
        precondition(briefOnly == true,"Task prose leaked into the compact action label")
        if CommandLine.arguments.contains("--side") {
            let screen=ClawdCallIslandScreen.current[0].visibleFrame,point=CGPoint(x:screen.minX+1,y:screen.midY)
            presentation.beginDrag?(CGPoint(x:surface.window!.frame.midX,y:surface.window!.frame.maxY-30))
            presentation.updateDrag?(point);presentation.endDrag?(point);presentation.activateCharacter()
            island=try await ready();try await Task.sleep(for:.milliseconds(550))
            guard let strip=surface.window!.childWindows?.first(where:{$0.identifier?.rawValue == "PlaudeClawdSideFlyout" && $0.isVisible}),surface.window!.frame.width == 64,strip.frame.width>strip.frame.height,presentation.edge == .left else { throw RPCError("Permission side strip did not stay anchored to the rail") }
            let geometry=try await island.evaluateJavaScript("(()=>{const t=document.querySelector('.call-approval-title').getBoundingClientRect(),a=document.querySelector('[data-approval-allow]').getBoundingClientRect();return {fits:document.documentElement.scrollWidth<=innerWidth+1,stacked:a.top>=t.bottom-1,width:innerWidth}})()") as! [String:Any]
            precondition(geometry["fits"] as? Bool == true && (geometry["width"] as? Double ?? 0)>260,"Side approval clipped the original horizontal decision row")
            try await screenshot("side-strip",island)
        }
        store.setInterfaceLocale("ja-JP");try await Task.sleep(for:.milliseconds(180))
        let localized=try await island.evaluateJavaScript("document.documentElement.lang==='ja-JP' && document.documentElement.scrollWidth<=innerWidth+1") as! Bool
        precondition(localized,"Localized permission controls overflowed the compact card")
        try await screenshot("island-japanese-long-title",island)
        store.setInterfaceLocale("zh-CN");try await Task.sleep(for:.milliseconds(450))
        _=try await island.evaluateJavaScript("document.querySelector('button[aria-haspopup=menu]').click();void 0")
        let floating=try await menuReady()
        precondition(floating.window?.parent === island.window && surface.containsPresentationWindow(floating.window),"A real child-menu click would dismiss the whole call tray")
        let unrelated=NSWindow(contentRect:.zero,styleMask:.borderless,backing:.buffered,defer:false)
        precondition(!surface.containsPresentationWindow(unrelated),"An unrelated window was treated as call controls")
        try await Task.sleep(for:.milliseconds(550))
        let policies=try await floating.evaluateJavaScript("Array.from(document.querySelectorAll('[role=menuitem]')).map(n=>n.textContent).join('|')") as! String
        precondition(policies.contains("本次会话允许") && policies.contains("始终允许") && policies.contains("始终拒绝"),"A persistent choice was lost in the original split menu")
        try await screenshot("island-policy-menu",floating)
        precondition(store.referenceMenu?.externalPresentation == true && store.nativeMenuDepth == 1)
        if review { try await Task.sleep(for:.seconds(20)) }
        surface.window!.appearance=NSAppearance(named:.darkAqua)
        try await Task.sleep(for:.milliseconds(150));try await screenshot("island-dark",island)
        presentation.dismiss();try await Task.sleep(for:.milliseconds(250))
        precondition(presentation.tray == nil && call.pendingPermissions.count == 1 && store.referenceMenu == nil && store.nativeMenuDepth == 0,"Dismissing lost the approval or left its detached menu interactive")
        presentation.toggle(.approval)
        presentation.setDragging(true);presentation.setDragging(false)
        precondition(presentation.hasCollapsedPermission && presentation.tray == nil,"Dragging hid the pending approval entry")
        presentation.showConversation();presentation.showIsland()
        precondition(presentation.hasCollapsedPermission && presentation.tray == nil,"Changing call surfaces forgot the collapsed approval")
        presentation.toggle(.approval)
        let reopened=try await ready()
        precondition(!store.resolveFromCompanion(session:"old-worker",requestID:worker.id,optionID:"opaque-once"))
        _=try await reopened.evaluateJavaScript("document.querySelector('[data-testid=permission-opaque-deny]').click();void 0")
        try await wait("denied exact worker",{call.pendingPermissions.isEmpty && presentation.tray == nil})
        precondition(sent == ["rpc-call:opaque-once","rpc-worker:opaque-deny"])
        inject("current-worker","rpc-worker-policy")
        try await wait("second policy request",{call.pendingPermissions.count == 1 && presentation.tray == .approval})
        let policySource=try await ready();try await Task.sleep(for:.milliseconds(550))
        _=try await policySource.evaluateJavaScript("document.querySelector('button[aria-haspopup=menu]').click();void 0")
        let policyMenu=try await menuReady();try await Task.sleep(for:.milliseconds(550))
        _=try await policyMenu.evaluateJavaScript("Array.from(document.querySelectorAll('[role=menuitem]')).find(n=>n.textContent.includes('本次会话允许')).click();void 0")
        try await wait("native persistent option receipt",{call.pendingPermissions.isEmpty && store.referenceMenu == nil && store.nativeMenuDepth == 0})
        precondition(sent.last == "rpc-worker-policy:opaque-session","Detached menu changed the backend option ID")
        precondition(store.permissions.count == 1 && store.sessionID == "main" && store.draft == "主窗口草稿")
        call.end()
        precondition(call.pendingPermissions.isEmpty && store.permissions.count == 1)
        try "PASS: original call and sharing-island ApprovalCard; five opaque option IDs; duplicate guard; failure retains and retries; exact RPC; stale/cross-session rejected; old lifetime and ordinary task excluded; dismiss/reopen; light/dark; ordinary permission and draft retained.\n".write(to:folder.appendingPathComponent("native-permissions.txt"),atomically:true,encoding:.utf8)
        print("PASS: call permissions, original WebKit controls, scope/lifetime and failure recovery")
    }
}

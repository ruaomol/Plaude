import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct DialogComponentChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.dialog-components."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!,folder=FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            defer { defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder) }
            var sent:[String]=[],permissionFailure=true
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),permissionReply:{ id,option in
                if permissionFailure { throw RPCError("连接暂时中断，请重试。") }
                sent.append(id.string+":"+(option ?? "cancel"))
            })
            func wait(_ ms:Int=100) async { try! await Task.sleep(for:.milliseconds(ms)) }
            @MainActor func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
            @MainActor func editors(_ view:NSView)->[ComposerTextView] { (view as? ComposerTextView).map{[$0]} ?? view.subviews.flatMap(editors) }
            @MainActor func script(_ web:WKWebView,_ script:String) async->Any { (try! await web.evaluateJavaScript(script)) ?? NSNull() }
            @MainActor func checkClay(_ web:WKWebView,_ selector:String) async {
                let colors=await script(web,"""
                (()=>{
                    const button=document.querySelector(\(String(reflecting:selector))),probe=document.createElement('span');
                    button.append(probe);
                    const color=token=>{probe.style.color='var('+token+')';return getComputedStyle(probe).color;};
                    const result={accent:color('--cds-fill-accent'),primary:color('--cds-fill-primary'),danger:color('--cds-fill-danger'),hover:color('--cds-fill-primary-hover'),paint:getComputedStyle(button.querySelector('[data-cds-part=paint]')).backgroundColor,focus:getComputedStyle(button).getPropertyValue('--cds-focus-shadow')};
                    probe.remove();return result;
                })()
                """) as! [String:String]
                for role in ["accent","primary","danger","paint"] {
                    precondition(colors[role]=="rgb(198, 97, 63)","Decision \(role) did not use Claude clay: \(colors)")
                }
                precondition(colors["hover"]=="rgb(217, 119, 87)" && colors["focus"]!.contains("#c6613f"),"Focus or hover retained the source blue/red palette: \(colors)")
            }
            @MainActor func ready(_ host:NSView,_ selector:String) async->WKWebView {
                for _ in 0..<150 {
                    if let web=webs(host).first,(try? await web.evaluateJavaScript("!!document.querySelector("+String(reflecting:selector)+")")) as? Bool == true { return web }
                    await wait(30)
                }
                fatalError("Original component did not mount: "+selector+"; native error="+(store.error ?? "none"))
            }
            var attempts=0,received="",fail=true
            var release:CheckedContinuation<Void,Never>?
            let request=AppConfirmationRequest(title:"重命名对话",confirmLabel:"保存",field:.init(label:"对话标题",value:"关于界面和一些小想法",maximum:20)) { value in
                attempts+=1;received=value
                await withCheckedContinuation { release=$0 }
                if fail { throw RPCError("暂时无法保存，请重试。") }
            }
            store.presentConfirmation(request)
            let invalid=await store.confirmAction(id:request.id.uuidString,value:" ")
            let tooLong=await store.confirmAction(id:request.id.uuidString,value:String(repeating:"a",count:21))
            precondition(!invalid && !tooLong && attempts==0)
            store.confirmationError=nil
            let host=NSHostingView(rootView:DialogBackdrop().appConfirmationHost().environmentObject(store))
            let window=NSWindow(contentRect:.init(x:0,y:0,width:940,height:660),styleMask:[.borderless],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.title="Plaude isolated component test";window.contentView=host
            // Do not take keyboard focus or show a test window on the user's desktop.
            let web=await ready(host,"input")
            precondition(editors(host).allSatisfy{!$0.isEditable},"Underlying native composer remained editable")
            let focused=await script(web,"document.activeElement.tagName") as! String
            precondition(focused=="INPUT","Original field did not receive document focus")
            await checkClay(web,"[role=alertdialog] button:last-child")
            _=await script(web,"document.querySelector('[role=alertdialog] button:last-child').click();void 0")
            while release==nil { await Task.yield() }
            precondition(store.confirmationPending)
            let duplicate=await store.confirmAction(id:request.id.uuidString,value:"duplicate")
            store.cancelConfirmation();store.requestSessionDeletion([.init(id:"blocked",title:"blocked",cwd:"",updatedAt:"")])
            precondition(!duplicate && attempts==1 && store.confirmation?.id==request.id && store.sessionDeletion.isEmpty)
            release?.resume();release=nil
            _=await ready(host,"[role=alert]")
            let fieldValue=await script(web,"document.querySelector('input').value") as! String
            precondition(fieldValue=="关于界面和一些小想法" && !store.confirmationPending,"Failed transaction lost text")
            fail=false
            _=await script(web,"document.querySelector('[role=alertdialog] button:last-child').click();void 0")
            while release==nil { await Task.yield() }
            release?.resume();release=nil;await wait(700)
            precondition(store.confirmation==nil && received==fieldValue && attempts==2)
            let remains=await script(web,"!!document.querySelector('[role=alertdialog][data-open]')") as! Bool
            precondition(!remains,"Source dialog remained interactive after close")
            precondition(editors(host).allSatisfy{$0.isEditable},"Closing dialog did not restore composer")
            let stale=await store.confirmAction(id:request.id.uuidString,value:"stale")
            precondition(!stale && attempts==2)
            let deletion=AppConfirmationRequest(title:"删除对话",message:"确定要删除这段对话吗？",confirmLabel:"删除",destructive:true) { _ in
                fatalError("Palette fixture must not confirm deletion")
            }
            store.presentConfirmation(deletion)
            _=await ready(host,"[role=alertdialog][data-open]")
            await checkClay(web,"[role=alertdialog] button:last-child")
            store.cancelConfirmation();await wait(700)
            // Exact original opaque IDs and every offered option, including
            // both reject kinds and a session-scoped persistent grant.
            func choice(_ id:String,_ kind:String,_ name:String)->JSON { .object(["optionId":.string(id),"kind":.string(kind),"name":.string(name)]) }
            let params:JSON = .object(["toolCall":.object(["kind":.string("execute"),"rawInput":.object(["command":.string("npm test"),"path":.string("./example-project")]),"content":.array([.object(["text":.string("检查构建结果与组件交互。")])])]),"options":.array([choice("opaque-no","reject_once","No"),choice("opaque-never","reject_always","Never"),choice("opaque-session","allow_always","Allow for this session"),choice("opaque-once","allow_once","Once")])])
            let permission=PermissionRequest(rpcID:.string("rpc-original"),params:params);store.permissions=[permission]
            let permissionHost=NSHostingView(rootView:PermissionCard(request:permission).environmentObject(store).frame(width:660))
            let other=NSWindow(contentRect:.init(x:0,y:0,width:660,height:420),styleMask:[.borderless],backing:.buffered,defer:false);other.isReleasedWhenClosed=false;other.contentView=permissionHost
            let approval=await ready(permissionHost,"[data-testid=permission-opaque-once]")
            let count=await script(approval,"document.querySelectorAll('[data-testid^=permission-]').length") as! Int
            precondition(count==4,"A backend permission choice disappeared")
            await checkClay(approval,"[data-testid=permission-opaque-once]")
            _=await script(approval,"document.querySelector('[data-testid=permission-opaque-once]').click();void 0")
            await wait(700)
            // The original 400 ms rearming guard may reject an early click.
            let hasFailure=await script(approval,"!!document.querySelector('[role=alert]')") as! Bool
            if !hasFailure { _=await script(approval,"document.querySelector('[data-testid=permission-opaque-once]').click();void 0");await wait(150) }
            let reported=await script(approval,"!!document.querySelector('[role=alert]')") as! Bool
            precondition(store.permissions.count==1 && sent.isEmpty && reported && store.error==nil,"Permission failure was discarded or duplicated outside the card")
            permissionFailure=false
            _=await script(approval,"document.querySelector('[data-testid=permission-opaque-session]').click();void 0");await wait(150)
            precondition(store.permissions.isEmpty && sent==["rpc-original:opaque-session"],"RPC or choice ID changed")
            precondition(!store.resolve(permission,optionID:"opaque-once") && sent.count==1,"Stale permission sent twice")
            store.permissions=[permission]
            precondition(!store.resolve(permission,optionID:"invented") && sent.count==1)
            precondition(store.resolve(permission,optionID:nil) && sent.last=="rpc-original:cancel")
            window.orderOut(nil);other.orderOut(nil)
            print("PASS: installed CDS field focus, native composer blocked/restored, field limits, pending duplicate and cancel guard, error retains text, retry, original exit transition; rename, delete and permission paint/focus/hover use Claude clay in WebKit; all four permission options and exact RPC IDs, failure retained, stale/unlisted rejection")
            app.terminate(nil)
        };app.run()
    }
}
private struct DialogBackdrop:View {
    var body:some View {
        ZStack {
            Theme.canvas
            NativeComposer(text:.constant("unsent draft"),height:.constant(60),enabled:true,onSubmit:{fatalError("Underlying composer submitted")}).frame(height:60)
        }
    }
}

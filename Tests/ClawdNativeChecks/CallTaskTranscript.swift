import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct CallTaskTranscriptChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.call-task-transcript."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
            let index=FileManager.default.temporaryDirectory.appendingPathComponent(suite+".json")
            defer { try? FileManager.default.removeItem(at:index) }
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:index);store.isConnected=true;store.sessionID="voice";store.mode = .chat
            var opens:[String]=[];store.openCallTaskInMainWindow={ opens.append($0.id) }
            func task(_ status:String)->ClawdBackgroundTask { .init(.object(["id":.string("owned-task"),"parentID":.string("voice"),"sessionID":.string("worker"),"title":.string("整理今天的工作笔记"),"status":.string(status),"result":.string(status == "completed" ? "笔记整理好了，三个待办放在一起了。":"")])) }
            store.callBackgroundTasks=[task("running")]
            store.transcript.user(CompanionDialogue.callGreeting)
            store.transcript.items.append(.init(kind:.assistant,text:"喂，今天怎么样？"))
            store.transcript.user("把今天的工作笔记整理一下")
            store.transcript.items.append(.init(id:"handoff",kind:.tool,text:"{\"task_id\":\"owned-task\",\"session_id\":\"worker\"}",title:"start_background_task",status:"completed"))
            store.transcript.items.append(.init(kind:.assistant,text:"我整理一下，等下跟你说。"))
            let root=NSHostingView(rootView:ChatTranscriptSurface().environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion,true))
            let window=NSWindow(contentRect:CGRect(x:80,y:80,width:840,height:640),styleMask:[.titled],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.title="Plaude call task transcript QA";window.contentView=root;window.orderFrontRegardless()
            @MainActor func web(_ view:NSView)->WKWebView? { (view as? WKWebView) ?? view.subviews.lazy.compactMap { web($0) }.first }
            for _ in 0..<100 {
                root.layoutSubtreeIfNeeded()
                if web(root) != nil { break }
                try! await Task.sleep(for:.milliseconds(30))
            }
            let browser=web(root)!
            @MainActor func wait(_ script:String) async {
                for _ in 0..<150 {
                    if (try? await browser.evaluateJavaScript(script)) as? Bool == true { return }
                    try! await Task.sleep(for:.milliseconds(40))
                }
                fatalError("Missing native web state: "+script)
            }
            let folder=URL(fileURLWithPath:"Artifacts/clawd-task-transcript")
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            @MainActor func capture(_ name:String) async {
                try! await Task.sleep(for:.milliseconds(100))
                let image=try! await browser.takeSnapshot(configuration:nil)
                try! NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png,properties:[:])!.write(to:folder.appendingPathComponent(name+".png"))
            }
            await wait("!!document.querySelector('.call-task-card[data-task-id=\"owned-task\"]')")
            await wait("(()=>{const card=document.querySelector('.call-task-card'),title=card.querySelector('.call-task-card-title'),turn=card.closest('.assistant-turn');return card.getBoundingClientRect().width<=421&&title.getBoundingClientRect().left-card.getBoundingClientRect().left<45&&turn.textContent.indexOf('我整理一下')<turn.textContent.indexOf('整理今天')})()")
            let eventCount=try! await browser.evaluateJavaScript("document.querySelectorAll('.companion-event').length");precondition(eventCount as! Int == 1)
            let markup=try! await browser.evaluateJavaScript("document.querySelector('.call-task-card-open').outerHTML")
            try! (markup as! String).write(to:folder.appendingPathComponent("task-markup.html"),atomically:true,encoding:.utf8)
            await capture("voice-task-running")
            _=try! await browser.evaluateJavaScript("document.querySelector('.call-task-card-open').click();void 0")
            try! await Task.sleep(for:.milliseconds(100));precondition(opens==["owned-task"],"Native task entry did not receive the real owned ID")
            _=try! await browser.evaluateJavaScript("window.webkit.messageHandlers.chat.postMessage({action:'openCallTask',value:'unowned',sessionID:'voice'});void 0")
            try! await Task.sleep(for:.milliseconds(80));precondition(opens.count==1)
            store.callBackgroundTasks=[task("completed")]
            await wait("document.querySelector('.call-task-card')?.dataset.state==='completed'")
            await wait("(()=>{const card=document.querySelector('.call-task-card');return Math.abs(card.querySelector('.call-task-card-title').getBoundingClientRect().left-card.querySelector('.call-task-card-result').getBoundingClientRect().left)<1})()")
            await capture("voice-task-completed")
            store.sessionID="worker";store.mode = .code;store.isRunning=true;store.transcript=Transcript()
            store.transcript.user("整理今天的工作笔记，保留三个待办。把完整上下文留在这个任务里。")
            store.transcript.items.append(.init(kind:.assistant,text:"我先把记录和待办分开。"))
            store.transcript.items.append(.init(id:"read",kind:.tool,text:"内容已读取",title:"read_file: notes.md",status:"completed",input:.object(["path":.string("/tmp/notes.md")])))
            store.transcript.items.append(.init(id:"write",kind:.tool,title:"write_file: summary.md",status:"in_progress",input:.object(["path":.string("/tmp/summary.md")])))
            store.callBackgroundTasks=[task("running")]
            await wait("!!document.querySelector('[data-session=worker] .call-task-context')")
            let surface=try! await browser.evaluateJavaScript("document.documentElement.dataset.surface");precondition(surface as! String == "chat")
            let collapsed=try! await browser.evaluateJavaScript("!!document.querySelector('.call-task-brief:not([open])')");precondition(collapsed as! Bool)
            await capture("worker-running")
            store.isRunning=false;store.callBackgroundTasks=[task("completed")]
            store.transcript.items.append(.init(kind:.assistant,text:"笔记整理好了，三个待办放在一起了。"))
            await wait("document.querySelector('.call-task-context-status')?.textContent.includes('已完成')===true")
            await capture("worker-completed")
            window.orderOut(nil);defaults.removePersistentDomain(forName:suite)
            print("PASS: actual WebKit call events, owned native task links, unowned rejection, live worker lifecycle, conversation timeline in Code worker, collapsed brief and completed result")
            app.terminate(nil)
        };app.run()
    }
}

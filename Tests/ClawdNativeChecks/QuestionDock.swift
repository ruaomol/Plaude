import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct QuestionDockChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.question-dock."+UUID().uuidString
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let defaults=UserDefaults(suiteName:suite)!,preferences=InterfacePreferences(defaults:defaults)
            preferences.desktopClawdEnabled=false;preferences.motion="reduced"
            var replies:[JSON]=[]
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"),questionReply:{id,result in replies.append(.object(["id":id,"result":result]))})
            store.isConnected=true;store.sessionID="question-session";store.isRunning=true;store.sessionTitle="提问交互回归"
            store.transcript.user("请先确认需求，再继续。")
            store.transcript.items.append(.init(kind:.assistant,text:"有几处想先确认一下。"))
            let questions:JSON = .array([
                .object(["question":.string("这份总结主要给谁看？"),"choices":.array([.string("团队内部同步"),.string("给客户或外部方")])]),
                .object(["question":.string("内容需要包含哪些部分？"),"multi_select":.bool(true),"choices":.array([.string("结论与判断"),.string("数据与图表")])]),
                .object(["question":.string("还有什么特别注意的？"),"choices":.array([])])])
            @MainActor func tool(_ id:String) { store.client.onUpdate?("question-session",.object(["sessionUpdate":.string("tool_call"),"toolCallId":.string(id),"title":.string("clarify"),"status":.string("in_progress"),"rawInput":.object(["questions":questions])])) }
            @MainActor func ask(_ index:Int,_ rpc:Int) {
                let q=questions.array[index]
                let schema:JSON=index==1 ? .object(["type":.string("array"),"items":.object(["type":.string("string"),"enum":q["choices"]])]) : .object(["type":.string("string"),"enum":q["choices"]])
                store.client.onQuestion?(.number(Double(rpc)),.object(["sessionId":.string("question-session"),"mode":.string("form"),"message":q["question"],"requestedSchema":.object(["properties":.object(["answer":schema])])]))
            }
            tool("q-tool")
            let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(preferences).environment(\.plaudeReduceMotion,true))
            let window=NSWindow(contentRect:CGRect(x:40,y:40,width:1120,height:800),styleMask:[.titled,.closable,.resizable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.title="Plaude Question Regression";window.contentView=host;window.makeKeyAndOrderFront(nil)
            @MainActor func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
            @MainActor func dock() async -> WKWebView? {
                for _ in 0..<100 {
                    for web in webs(host) where web.url?.lastPathComponent == "controls.html" {
                        if (try? await web.evaluateJavaScript("!!document.querySelector('.question-dock')")) as? Bool == true { return web }
                    }
                    try! await Task.sleep(for:.milliseconds(40))
                }
                return nil
            }
            try! await Task.sleep(for:.milliseconds(500))
            let transcript=webs(host).first{$0.url?.lastPathComponent == "index.html"}!
            let before=try! await transcript.evaluateJavaScript("document.querySelectorAll('[data-ask-user-question]').length") as! Int
            precondition(before==0,"Tool-start alone fabricated an unanswered history form")
            ask(0,701)
            guard var web=await dock() else {preconditionFailure("Elicitation did not mount beside the composer")}
            let transcriptForms=try! await transcript.evaluateJavaScript("document.querySelectorAll('[data-ask-user-question]').length") as! Int
            precondition(transcriptForms==0,"Live question duplicated in transcript")
            _ = try! await web.evaluateJavaScript("document.querySelectorAll('.question-dock-option')[1].click();void 0")
            try! await Task.sleep(for:.milliseconds(100))
            _ = try! await web.evaluateJavaScript("document.querySelectorAll('.question-dock-option')[0].click();void 0")
            try! await Task.sleep(for:.milliseconds(100))
            precondition(store.activeQuestionPayload?["draft"]["page"].integer == 1,"Native owner did not retain question-page draft")
            let current=store.currentSession!
            store.newConversation()
            try! await Task.sleep(for:.milliseconds(100))
            precondition(store.activeQuestionPayload==nil)
            await store.openSession(current)
            guard let restored=await dock() else {preconditionFailure("Returning to a waiting conversation did not restore its deck")}
            web=restored
            let selected=try! await web.evaluateJavaScript("document.querySelectorAll('.question-dock-option[aria-pressed=true]').length") as! Int
            precondition(selected==1,"Navigation lost the unfinished multi-select draft")
            store.showSettings=true;try! await Task.sleep(for:.milliseconds(100));store.showSettings=false
            window.setContentSize(CGSize(width:800,height:680))
            try! await Task.sleep(for:.milliseconds(100))
            let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/question-dock-native.png"))
            _ = try! await web.evaluateJavaScript("document.querySelector('.question-dock-footer [aria-label=下一题]').click();void 0")
            try! await Task.sleep(for:.milliseconds(100))
            _ = try! await web.evaluateJavaScript("var t=document.querySelector('textarea');Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(t,'请保留原始数据');t.dispatchEvent(new Event('input',{bubbles:true}));void 0")
            try! await Task.sleep(for:.milliseconds(100))
            _ = try! await web.evaluateJavaScript("document.querySelector('[aria-label=提交回答]').click();void 0")
            try! await Task.sleep(for:.milliseconds(200))
            precondition(replies.count==1 && replies[0]["id"].integer==701 && replies[0]["result"]["content"]["answer"].string=="给客户或外部方")
            precondition(store.activeQuestionPayload==nil,"Submitted deck reopened before sequential requests finished")
            ask(1,702);ask(2,703)
            precondition(replies.count==3 && replies[1]["result"]["content"]["answer"].array == [.string("结论与判断")] && replies[2]["result"]["content"]["answer"].string=="请保留原始数据","Confirmed batch did not answer the gateway's sequential requests")
            store.client.onUpdate?("question-session",.object(["sessionUpdate":.string("tool_call_update"),"toolCallId":.string("q-tool"),"status":.string("completed")]))
            try! await Task.sleep(for:.milliseconds(200))
            let restoredTranscript=webs(host).first{$0.url?.lastPathComponent == "index.html"}!
            let history=try! await restoredTranscript.evaluateJavaScript("document.body.textContent") as! String
            precondition(history.contains("给客户或外部方") && history.contains("请保留原始数据") && !history.contains("未回答"),"History did not show the real answers")
            tool("q-direct");ask(0,704);store.draft="直接输入的回答"
            await store.send();ask(1,705);ask(2,706)
            precondition(store.draft.isEmpty && replies.count==6 && replies[3]["result"]["content"]["answer"].string=="直接输入的回答" && replies[4]["result"]["action"].string=="decline" && replies[5]["result"]["action"].string=="decline","Native direct reply did not resume the waiting tool")
            for name in ["parallel-a","parallel-b"] {
                store.client.onUpdate?("question-session",.object(["sessionUpdate":.string("tool_call"),"toolCallId":.string(name),"title":.string("clarify"),"status":.string("in_progress"),"rawInput":.object(["questions":.array([.object(["question":.string(name),"choices":.array([.string("A"),.string("B")])])])])]))
            }
            for (index,name) in ["parallel-a","parallel-b"].enumerated() {
                store.client.onQuestion?(.number(Double(800+index)),.object(["sessionId":.string("question-session"),"mode":.string("form"),"message":.string(name),"requestedSchema":.object(["properties":.object(["answer":.object(["type":.string("string"),"enum":.array([.string("A"),.string("B")])])])])]))
            }
            precondition(store.questions.map(\.itemID) == ["parallel-a","parallel-b"],"Concurrent tool requests were attached to the last question tool")
            window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try! FileManager.default.removeItem(at:folder)
            print("PASS: real RootView composer dock and transcript, no premature or duplicate history forms, native draft retention, narrow-window layout, real WebKit answer bridge, exact sequential ACP IDs and values, submitted history, direct composer reply resumes all questions")
            app.terminate(nil)
        };app.run()
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Opt-in, real model + native store + production WebKit controls. The caller
/// provides a disposable Pi profile; this never uses the user's chat data.
@main struct QuestionLiveCheck {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            if CommandLine.arguments.contains("--compile-only") { app.terminate(nil); return }
            let profile=CommandLine.arguments.dropFirst().first ?? ""
            precondition(profile.hasPrefix("plaude-style-qa-"),"A disposable profile is required")
            let suite="local.plaude.question-live."+UUID().uuidString,defaults=UserDefaults(suiteName:suite)!
            let folder=FileManager.default.temporaryDirectory.appendingPathComponent("plaude-question-live-"+UUID().uuidString)
            try! FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let store=AppStore(starting:false,defaults:defaults,sessionIndexURL:folder.appendingPathComponent("index.json"))
            store.profile=profile
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdEnabled=false;prefs.motion="reduced"
            let host=NSHostingView(rootView:RootView().environmentObject(store).environmentObject(prefs).environment(\.plaudeReduceMotion,true))
            let window=NSWindow(contentRect:CGRect(x:40,y:40,width:1120,height:820),styleMask:[.titled,.closable],backing:.buffered,defer:false)
            window.isReleasedWhenClosed=false;window.title="Plaude Live Question QA";window.contentView=host;window.makeKeyAndOrderFront(nil)
            @MainActor func webs(_ view:NSView)->[WKWebView] { (view as? WKWebView).map{[$0]} ?? view.subviews.flatMap(webs) }
            var report:[String:Any]=["passed":false,"isolatedProfile":true,"realNativeStore":true,"realWebKitControls":true]
            do {
                await store.connect()
                guard store.isConnected else {throw RPCError(store.error ?? "Could not connect")}
                report["model"]=store.modelName
                store.draft="""
                这是隔离环境里的界面集成测试。请实际调用 clarify 工具，用一次调用提出三道题并等我提交，题目分别为：
                1. QA_SINGLE：单选，选项为 UI_A 和 UI_B。
                2. QA_MULTI：多选，选项为 UI_X 和 UI_Y。
                3. QA_TEXT：没有预设选项，让我填写文字。
                收到工具结果后，简短列出我实际给出的全部答案。不要访问文件、网页或调用其他工具。
                """
                let sending=Task { await store.send() }
                var interactions=0,captured=false,forms=Set<String>()
                for _ in 0..<900 {
                    try await Task.sleep(for:.milliseconds(200))
                    if let payload=store.activeQuestionPayload {
                        forms.insert(payload["itemID"].string)
                        for web in webs(host) where web.url?.lastPathComponent == "controls.html" {
                            guard (try? await web.evaluateJavaScript("!!document.querySelector('.question-dock-options')")) as? Bool == true else {continue}
                            if !captured {
                                let bitmap=host.bitmapImageRepForCachingDisplay(in:host.bounds)!;host.cacheDisplay(in:host.bounds,to:bitmap)
                                try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/rea/question-dock-live-native.png"));captured=true
                            }
                            let didAct=try await web.evaluateJavaScript("""
                            (()=>{const root=document.querySelector('.question-dock');if(!root||root.getAttribute('aria-busy')==='true')return false;
                            const options=[...root.querySelectorAll('.question-dock-option')],multi=!!root.querySelector('.question-dock-checkbox');
                            if(options.length&&multi){const missing=options.find(o=>o.getAttribute('aria-pressed')!=='true');if(missing){missing.click();return true;}}
                            if(options.length&&!multi){options.at(-1).click();return true;}
                            if(!options.length){const text=root.querySelector('textarea');if(!text)return false;if(text.value!=='UI_FREE_TEXT'){Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype,'value').set.call(text,'UI_FREE_TEXT');text.dispatchEvent(new Event('input',{bubbles:true}));return true;}}
                            const next=root.querySelector('.question-dock-footer button[aria-label]');if(next&&!next.disabled){next.click();return true;}return false;})()
                            """) as? Bool ?? false
                            if didAct { interactions += 1 }
                        }
                    }
                    if !store.isRunning && !store.isSubmitting && !store.isLoading && store.lastStopReason == "end_turn" { break }
                    if let error=store.error,!store.isRunning {throw RPCError(error)}
                }
                guard !store.isRunning,store.lastStopReason == "end_turn" else {store.cancel();throw RPCError("Model did not complete after the real question interaction")}
                await sending.value
                let answers=store.questionAnswers.values.flatMap{$0.values},reply=store.transcript.items.filter{$0.kind == .assistant}.map(\.text).joined(separator:"\n")
                guard answers.contains("UI_B"),answers.contains(where:{$0.contains("UI_X")&&$0.contains("UI_Y")}),answers.contains("UI_FREE_TEXT"),reply.contains("UI_B"),reply.contains("UI_FREE_TEXT") else {throw RPCError("Model or tool did not receive all three actual UI answers")}
                report["passed"]=true;report["interactions"]=interactions;report["questionForms"]=forms.count
                report["answers"]=Array(answers);report["reply"]=reply;report["continuedAfterSubmission"]=true
                report["dialogDismissed"]=store.activeQuestionPayload == nil
                let id=store.sessionID!
                for _ in 0..<3 {
                    await store.refreshSessions()
                    guard store.sessions.contains(where:{$0.id == id}) else { throw RPCError("The just-completed real conversation disappeared during catalog refresh") }
                }
                report["catalogStableAfterReply"]=true
            } catch { report["error"]=error.localizedDescription }
            store.client.stop();window.orderOut(nil);defaults.removePersistentDomain(forName:suite);try? FileManager.default.removeItem(at:folder)
            let data=try! JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys])
            print(String(decoding:data,as:UTF8.self));fflush(stdout)
            app.terminate(nil)
        };app.run()
    }
}

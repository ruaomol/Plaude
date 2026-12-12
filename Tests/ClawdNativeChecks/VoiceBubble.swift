import AppKit
import PiKit
@testable import Plaude

@MainActor private final class DictationProbe:DictationSession {
    var onPartial:((String)->Void)?
    var onError:((String)->Void)?
    var onStatus:((String)->Void)?
    var onLevel:((Float)->Void)?
    var final="最终识别结果"
    var cancellations=0
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { final }
    func cancel() { cancellations += 1 }
}

@main struct VoiceBubbleChecks {
    @MainActor static func main() {
        let app=NSApplication.shared;app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let suite="local.plaude.voice-bubble."+UUID().uuidString
            let defaults=UserDefaults(suiteName:suite)!
            let prefs=InterfacePreferences(defaults:defaults);prefs.desktopClawdDetached=true;prefs.motion="reduced"
            let store=AppStore(starting:false,defaults:defaults);store.mode = .code;store.isConnected=true;store.draft="主窗口草稿"
            let engine=DictationProbe()
            let voice=VoiceInput(requestMicrophone:{true},makeSession:{engine})
            let controller=DesktopClawdController(store:store,preferences:prefs,defaults:defaults,voice:voice)
            try! await Task.sleep(for:.milliseconds(220));controller.showQuickChat()
            try! await Task.sleep(for:.milliseconds(180))
            let bubble=app.windows.first { $0.identifier?.rawValue == "PlaudeClawdBubble" } as! ClawdBubbleWindow
            controller.quickDraft="已有草稿"
            let original=controller.selectedConversation!
            let event=NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:.command,timestamp:1,windowNumber:bubble.windowNumber,context:nil,characters:"d",charactersIgnoringModifiers:"d",isARepeat:false,keyCode:2)!
            precondition(bubble.performKeyEquivalent(with:event),"Bubble did not handle Cmd-D")
            try! await Task.sleep(for:.milliseconds(180))
            precondition(voice.active && voice.phase == .listening && !controller.canSubmit)
            engine.onPartial?("你好");engine.onLevel?(0.08)
            try! await Task.sleep(for:.milliseconds(180))
            precondition(controller.quickDraft == "已有草稿 你好" && store.draft == "主窗口草稿" && voice.level == 0.08)
            precondition(bubble.frame.width == 152 && bubble.frame.height <= bubble.model.metrics.composerMaxHeight,"Recording expanded into a large quick-chat window")
            let view=bubble.contentView!;view.layoutSubtreeIfNeeded();view.displayIfNeeded()
            let bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try! bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"Artifacts/clawd-performance/pixel-voice-listening.png"))
            let request=PermissionRequest(rpcID:.number(7),params:.object(["toolCall":.object(["title":.string("确认命令")]),"options":.array([.object(["optionId":.string("allow-once"),"kind":.string("allow_once")])])]))
            store.permissions=[request]
            engine.onPartial?(String(repeating:"这是需要保留的语音草稿。",count:10))
            try! await Task.sleep(for:.milliseconds(220))
            precondition(voice.active && bubble.isComposing && bubble.model.pendingDecision != nil && bubble.frame.height<=bubble.model.metrics.composerMaxHeight,"Request interrupted recording or clipped the compact input")
            store.permissions=[]
            controller.cancelQuickDictation(restore:true)
            precondition(!voice.active && controller.quickDraft == "已有草稿" && engine.cancellations > 0)
            controller.toggleQuickDictation();try! await Task.sleep(for:.milliseconds(80))
            engine.onPartial?("中途结果");controller.toggleQuickDictation()
            try! await Task.sleep(for:.milliseconds(180))
            precondition(!voice.active && controller.quickDraft == "已有草稿 最终识别结果" && store.sessionID == nil,"Finishing dictation sent a prompt or lost final text")
            controller.toggleQuickDictation();try! await Task.sleep(for:.milliseconds(80))
            let stale=engine.onPartial
            controller.selectConversation(.init(id:"other",title:"另一个会话",mode:.code,workspace:"",activity:.init(sessionID:"other",phase:.idle),running:false,permissions:[],question:nil,reply:"",lastUser:""))
            stale?("迟到的识别结果")
            precondition(!voice.active && controller.quickDraft.isEmpty,"Recognition leaked into a different conversation")
            controller.selectConversation(original);controller.toggleQuickDictation();try! await Task.sleep(for:.milliseconds(80))
            engine.onPartial?("应保留的语音草稿")
            let hiddenLate=engine.onPartial
            store.mode = .chat;try! await Task.sleep(for:.milliseconds(180))
            precondition(voice.active && bubble.isVisible && bubble.isComposing,"Chat switch interrupted desktop dictation")
            engine.onPartial?("切换后继续识别")
            precondition(controller.quickDraft.contains("切换后继续识别"))
            prefs.desktopClawdEnabled=false;try! await Task.sleep(for:.milliseconds(180))
            let preserved=controller.quickDraft;hiddenLate?("隐藏后的错误回写")
            precondition(!voice.active && !bubble.isVisible && controller.quickDraft == preserved && store.draft == "主窗口草稿")
            controller.stop();defaults.removePersistentDomain(forName:suite)
            let denied=VoiceInput(requestMicrophone:{false},makeSession:{preconditionFailure("Permission denial created a microphone session")})
            denied.start { _ in preconditionFailure("Denied microphone produced text") }
            try! await Task.sleep(for:.milliseconds(80))
            precondition(!denied.active && denied.error != nil && !denied.requestingPermission)
            print("PASS: native voice adapter, Cmd-D, native reception UI, partial/final text, cancel rollback, independent drafts, session/hide cleanup and permission denial; no microphone opened by fixtures")
            app.terminate(nil)
        }
        app.run()
    }
}

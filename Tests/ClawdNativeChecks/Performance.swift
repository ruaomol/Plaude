import AppKit
import PiKit
@testable import Plaude

@main struct ClawdPerformanceChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let root = URL(fileURLWithPath: "Artifacts/clawd-performance", isDirectory: true)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                let suite = "local.plaude.performance-checks." + UUID().uuidString
                let defaults = UserDefaults(suiteName: suite)!
                let prefs = InterfacePreferences(defaults: defaults); prefs.motion = "reduced"
                let store = AppStore(starting: false,defaults:defaults); store.mode = .code; store.isConnected = true; store.sessionID = "fixture"
                let window = ClawdDesktopPanel(contentRect: CGRect(x: 350,y: 260,width: 120,height: 120), styleMask: [.borderless], backing: .buffered, defer: false)
                window.backgroundColor = .clear; window.isOpaque = false; window.isReleasedWhenClosed = false
                window.orderFrontRegardless()
                let director = ClawdPerformanceDirector(store: store, preferences: prefs, dryRun: true)
                let screen = NSScreen.main!.visibleFrame
                let torso = CGRect(x: window.frame.midX-20, y: window.frame.minY+10.6667, width: 40, height: 26.6667)
                var row = ClawdConversation(id: "fixture", title: "桌宠验收", mode: .code, workspace: "", activity: .init(sessionID: "fixture", phase: .idle), running: false, permissions: [], question: nil, reply: "旧的历史回复", lastUser: "旧问题", replyID: "old", turnID: "old-turn")
                func revised(_ old: ClawdConversation, phase: DesktopClawdPhase? = nil, reply: String? = nil, running: Bool? = nil, replyID: String? = nil, turnID: String? = nil, cancelled: Bool? = nil) -> ClawdConversation {
                    .init(id: old.id, title: old.title, mode: old.mode, workspace: old.workspace, activity: phase.map { .init(sessionID: old.id, phase: $0) } ?? old.activity, running: running ?? old.running, permissions: old.permissions, question: old.question, reply: reply ?? old.reply, lastUser: old.lastUser, replyID: replyID ?? old.replyID, turnID: turnID ?? old.turnID, questionRequest: old.questionRequest, cancelled: cancelled ?? old.cancelled,companionTurnID:turnID ?? old.companionTurnID)
                }
                @MainActor func update(_ row: ClawdConversation, visible: Bool = true, entry: Bool = false) {
                    director.update(rows: [row], dominant: row.activity, phase: row.activity.phase, frame: torso, screen: screen, owner: window, visible: visible, dragging: false, menu: false, entry: entry, typing: false, reduced: true)
                }
                func pause(_ ms: Int) async throws { try await Task.sleep(for: .milliseconds(ms)) }
                @MainActor func capture(_ name: String, _ view: NSView) throws {
                    view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
                    guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { fatalError("No native snapshot") }
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    precondition(bitmap.pixelsWide > 40 && bitmap.pixelsHigh > 30)
                    precondition((bitmap.colorAt(x: 0,y: 0)?.alphaComponent ?? 1) < 0.05, "Pixel corner has an opaque rectangular backdrop")
                    try bitmap.representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent(name+".png"))
                }
                update(row); precondition(!director.isSpeaking && !director.bubble.isVisible, "Old history was replayed")
                director.beginDialogue(session:row.id)
                row = revised(row, phase: .thinking, reply: "", running: true, replyID: "new", turnID: "new-turn")
                update(row); try await pause(250); update(row)
                precondition(!director.bubble.isVisible, "A short thinking state flashed")
                try await pause(420); update(row)
                precondition(director.bubble.isVisible && !director.bubble.ignoresMouseEvents && !director.bubble.canBecomeKey)
                row = revised(row, phase: .attention, reply: "你好，小螃蟹已经准备好了。我们一起把这个项目做完吧。", running: false)
                update(row); try await pause(850); update(row)
                precondition(director.isSpeaking && director.audio.scheduledUnits > 0, "Native phonemes did not follow a real new reply")
                precondition(director.bubble.model.content?.kind == .reply)
                try capture("reply-light", director.bubble.contentView!)
                let cancellations = director.audio.cancellations
                let params: JSON = .object(["toolCall": .object(["title": .string("确认命令"), "kind": .string("execute"), "rawInput": .object(["command": .string("git status --short")])]), "options": .array([.object(["optionId": .string("opaque-allow-7"), "kind": .string("allow_once")]), .object(["optionId": .string("opaque-deny-3"), "kind": .string("reject_once")])])])
                let permission = PermissionRequest(rpcID: .number(42), params: params)
                row = ClawdConversation(id: row.id, title: row.title, mode: row.mode, workspace: row.workspace, activity: .init(sessionID: row.id, phase: .notification), running: true, permissions: [permission], question: nil, reply: row.reply, lastUser: row.lastUser, replyID: row.replyID, turnID: row.turnID)
                update(row); try await pause(120)
                precondition(!director.isSpeaking && director.audio.cancellations > cancellations)
                precondition(director.bubble.model.content?.permission?.id == permission.id && !director.bubble.ignoresMouseEvents)
                precondition(!director.bubble.isKeyWindow, "An unsolicited decision stole keyboard focus")
                try capture("permission-light", director.bubble.contentView!)
                prefs.appearance = "dark"; update(row); try await pause(150)
                try capture("permission-dark", director.bubble.contentView!)
                let old = director.bubble.model.content!
                update(row, visible: false)
                precondition(!director.bubble.isVisible && director.bubble.parent == nil && !director.isSpeaking)
                director.bubble.model.answer?(old, 0, nil)
                precondition(store.permissions.isEmpty, "A stale bubble created or resolved a request")
                update(row); try await pause(100)
                row = revised(row, reply: row.reply+"取消后不应该说出来", cancelled: true); update(row)
                precondition(!director.isSpeaking)
                prefs.appearance = "light"
                var idle = ClawdConversation(id:"fixture",title:"Local",mode:.code,workspace:"",activity:.init(sessionID:"fixture",phase:.idle),running:false,permissions:[],question:nil,reply:"",lastUser:"",turnID:"idle-turn")
                update(idle)
                let syllables = director.audio.scheduledUnits
                for dream in ClawdDaydream.allCases {
                    precondition(director.daydream(dream),"Idle personality episode rejected")
                    try await pause(130)
                    precondition(director.bubble.model.content?.dream == dream, "Idle pose \(dream.rawValue) was not presented")
                    precondition(!director.bubble.ignoresMouseEvents, "Idle pose must accept the tap that dismisses its thought scene")
                    precondition(director.bubble.frame.width == 56 && director.bubble.frame.height == 50 && !director.bubble.hasShadow,"Daydream kept opaque speech-sized chrome")
                    try capture("dream-"+dream.rawValue,director.bubble.contentView!)
                    let view=director.bubble.contentView!,bitmap=view.bitmapImageRepForCachingDisplay(in:view.bounds)!
                    view.cacheDisplay(in:view.bounds,to:bitmap)
                    let alpha=bitmap.colorAt(x:0,y:0)!.alphaComponent
                    precondition(alpha < 0.05,"Daydream canvas lost its transparent corner for \(dream.rawValue): \(alpha)")
                }
                precondition(director.audio.scheduledUnits == syllables,"A daydream fabricated spoken model output")
                let busy = revised(idle,phase:.working,running:true,turnID:"busy-turn")
                update(busy)
                precondition(!director.daydream(.treasure) && director.bubble.model.content?.dream == nil,"A daydream represented task progress")
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("plaude-delivery-"+UUID().uuidString)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                defer { try? FileManager.default.removeItem(at:folder) }
                let url = folder.appendingPathComponent("hello.md")
                try "# 本地交付预览\n\n这份文件直接在桌宠旁边打开。\n\n- 保持主界面不变\n- 使用真实文件\n".write(to:url,atomically:true,encoding:.utf8)
                idle.turnID="gift-turn";update(idle)
                idle.deliverables=[LocalArtifact(url:url)!];idle.deliveryReady=true;update(idle);try await pause(160)
                precondition(director.bubble.model.content?.kind == .delivery && !director.bubble.ignoresMouseEvents)
                try capture("delivery",director.bubble.contentView!)
                director.bubble.model.openDelivery?(idle.deliverables);try await pause(250)
                precondition(director.bubble.model.interaction == .artifact && director.bubble.parent === window)
                precondition(store.previewFile == nil && store.attachmentPreview == nil,"Companion preview opened the main app preview")
                precondition(director.bubble.frame.width <= 250 && director.bubble.frame.height <= 220)
                try capture("artifact-preview",director.bubble.contentView!)
                update(idle,visible:false)
                precondition(!director.bubble.isVisible && !director.bubble.hasInteraction)
                director.bubble.model.openDelivery?(idle.deliverables)
                precondition(!director.bubble.isVisible,"A stale delivery reopened after hiding")
                // A pet dialogue is a real multi-turn session. Keep its last
                // answer and a direct follow-up action after the speech ends.
                idle.deliverables=[];idle.deliveryReady=false;idle.turnID="dialogue-before"
                update(idle);director.beginDialogue(session:idle.id);prefs.clawdBubbleSpeed=2
                var dialog=revised(idle,phase:.thinking,reply:"",running:true,replyID:"chat-one",turnID:"chat-one-turn")
                update(dialog)
                dialog=revised(dialog,phase:.attention,reply:"你好。",running:false);update(dialog)
                try await pause(1800);update(dialog)
                precondition(!director.isSpeaking && director.bubble.model.content?.kind == .reply && director.bubble.model.content?.canReply == true,"First dialogue became task completed")
                precondition(!director.bubble.ignoresMouseEvents,"Follow-up action cannot be clicked")
                let firstReply=director.bubble.model.content!.text
                var continuedSession=""
                director.bubble.model.continueDialogue={ continuedSession=$0 }
                director.bubble.model.continueDialogue?(director.bubble.model.content!.session)
                precondition(continuedSession == idle.id)
                dialog=revised(dialog,phase:.thinking,reply:"",running:true,replyID:"chat-two",turnID:"chat-two-turn");update(dialog)
                dialog=revised(dialog,phase:.attention,reply:"接着聊吧。",running:false);update(dialog)
                try await pause(2000);update(dialog)
                precondition(director.bubble.model.content?.kind == .reply && director.bubble.model.content?.text != firstReply && director.bubble.model.content?.canReply == true,"Second dialogue lost its session or answer")
                try capture("continuous-dialogue",director.bubble.contentView!)
                director.bubble.dismissInteraction();update(dialog)
                precondition(!director.bubble.isVisible,"Dismissed retained answer reopened")
                let freshChat=ClawdConversation(id:"fresh-dialogue",title:"新的桌宠对话",mode:.code,workspace:"",activity:.init(sessionID:"fresh-dialogue",phase:.attention),running:false,permissions:[],question:nil,reply:"继续对话。",lastUser:"你好",replyID:"fresh-reply",turnID:"fresh-turn",companionTurnID:"fresh-turn")
                let background=ClawdConversation(id:"background",title:"后台任务",mode:.code,workspace:"",activity:.init(sessionID:"background",phase:.working),running:true,permissions:[],question:nil,reply:"",lastUser:"")
                director.beginDialogue(session:freshChat.id)
                director.update(rows:[freshChat,background],dominant:background.activity,phase:.working,frame:torso,screen:screen,owner:window,visible:true,dragging:false,menu:false,entry:false,typing:false,reduced:true)
                try await pause(1800)
                precondition(director.bubble.model.content?.kind == .reply && director.bubble.model.content?.session == freshChat.id,"A busy background task swallowed a newly completed chat reply")
                director.stop()
                let phonemes = ClawdPhonemizer()
                for (text, language) in [("你好，准备好了吗？", "zh"), ("Hello, companion!", "en"), ("今日はいい天気ですね。", "ja")] {
                    let units: [ClawdSpeechUnit] = await withCheckedContinuation { continuation in phonemes.units(text, language: language) { continuation.resume(returning: $0) } }
                    precondition(!units.isEmpty && units.allSatisfy { $0.at >= 0 && $0.at < text.utf16.count && !$0.key.isEmpty }, "Pronunciation failed for \(language)")
                }
                for scale in [0.7, 1.0, 1.6] {
                    let metrics = ClawdSurfaceMetrics(bodyWidth: 40*scale)
                    for text in [String(repeating: "这是随本体缩放的长回复，包含中文和👨‍👩‍👧‍👦。", count: 12), String(repeating: "A small companion follows your real task. ", count: 12), String(repeating: "今日はいい天気ですね。", count: 12)] {
                        let pages = ClawdBubblePages.split(text, metrics: metrics)
                        precondition(pages.count > 1 && pages.allSatisfy { ClawdBubblePages.height($0, size: metrics.font, width: metrics.textWidth) <= metrics.lineHeight*3 })
                        precondition(pages.joined().filter { !$0.isWhitespace } == text.filter { !$0.isWhitespace }, "Pagination dropped text or split a grapheme")
                    }
                }
                let tone = ClawdSoundEffects.samples(.grab)
                precondition(!tone.isEmpty && tone.allSatisfy(\.isFinite) && tone.map(abs).max()! <= 0.85)
                prefs.clawdSoundVolume = 0
                let hardware = ClawdAudio(preferences: prefs, dryRun: false)
                hardware.setShown(true); hardware.cue(.pop)
                for _ in 0..<300 { if hardware.engineRunning { break };try await pause(10) }
                precondition(hardware.engineRunning, "Native audio output graph did not start")
                try await pause(120); hardware.stop(); prefs.clawdSoundVolume = 0.35
                let bubble = ClawdBubbleWindow()
                let question = UserQuestionRequest(rpcID: .number(51), params: .object(["sessionId": .string("fixture"), "mode": .string("form"), "message": .string("下一步想先做什么？"), "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "enum": .array([.string("检查代码与测试"), .string("先看看界面效果")])])])])]))!
                prefs.appearance = "light"
                let card = ClawdBubbleContent(id: "question", kind: .decision, text: question.message, icon: .decision, choices: question.choices, ownAnswer: true, session: "fixture", question: question)
                bubble.present(card, revealed: card.text, near: torso, screen: screen, owner: window, reduced: true)
                try await pause(180); try capture("question-light", bubble.contentView!)
                var moved = torso; moved.origin.x = screen.maxX-50
                bubble.present(card, revealed: card.text, near: moved, screen: screen, owner: window, reduced: true)
                precondition(bubble.frame.minX >= screen.minX && bubble.frame.maxX <= screen.maxX && bubble.frame.maxY <= screen.maxY)
                bubble.hide()
                bubble.anchor(to: torso, screen: screen, owner: window, reduced: true)
                bubble.showMenu([("快捷对话", ClawdWorkKind.think), ("打开 Plaude", .workspace), ("桌宠设置…", .context), ("隐藏桌宠", .rest)].enumerated().map { index, item in
                    .init(id: String(index), title: item.0, icon: item.1, symbol:[.chat,.window,.settings,.hide][index], perform: {})
                })
                try await pause(180); try capture("menu-light", bubble.contentView!)
                let menuLayout=ClawdMenuLayout(model:bubble.model)
                precondition(bubble.frame.width == menuLayout.width && bubble.frame.height == menuLayout.height && bubble.frame.width <= 240 && bubble.frame.height <= 310)
                bubble.hide(); window.orderOut(nil)
                prefs.appearance = "system"; defaults.removePersistentDomain(forName: suite)
                let checks = ["historicalReplyNotReplayed", "thinkingDelay", "activityClickThrough", "nativeSyllablePlayback", "nativeAudioOutputGraph", "decisionInterruptsSpeech", "decisionDoesNotStealFocus", "hiddenCancelsEverything", "staleDecisionIgnored", "cancelledTurnIsSilent", "zhEnJaPronunciation", "finiteBoundedPCM", "roundedCornersTransparent", "bubbleFitsScreen", "nativeContextMenu", "nativeThreeLinePagination", "tenNativeDaydreamScenes", "dreamsIndependentOfTaskAndSpeech", "realDeliveryOnly", "anchoredFilePreviewWithoutMain", "hiddenPreviewAndStaleDeliveryCleanup", "compactTranslucentDaydream", "twoTurnDialogueRetainsAnswerAndSession", "clickableContinuation", "retainedReplyDismissal", "freshDialogueSurvivesBusyBackgroundTask"]
                try JSONSerialization.data(withJSONObject: Dictionary(uniqueKeysWithValues: checks.map { ($0,"PASS") }), options: [.prettyPrinted,.sortedKeys]).write(to: root.appendingPathComponent("checks.json"))
                print("PASS: \(checks.count) native companion checks; rendered native Claude-style UI in Artifacts/clawd-performance")
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
}

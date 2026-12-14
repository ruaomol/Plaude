@testable import PiriAssistant
import AppKit
import SwiftUI
import WebKit
import ImageIO
import ScreenCaptureKit
import PiKit
@testable import Plaude
@testable import class PiriAssistant.PiriGestureCandidatePanel
@testable import class PiriAssistant.PiriController
@MainActor private final class ChannelMic: Plaude.DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    var continuous = false
    func configureForCall() { continuous = true }
    func start() { onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() {}
}
@MainActor private final class ChannelSpeaker: BotVoiceOutput {
    var onSpeaking: ((Bool, String) -> Void)?, onLevel: ((Float) -> Void)?, onError: ((String) -> Void)?
    var lines: [String] = []
    func enqueue(_ text: String, speaker: String) { lines.append(text); onSpeaking?(true, speaker) }
    func stop() { onSpeaking?(false, "") }
    func setMuted(_ muted: Bool) { if muted { stop() } }
}

@main struct CuetDuetChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute:NSAccessibility.Attribute(rawValue:"AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let fm = FileManager.default
        guard let home = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"], home.contains("/plaude-probe-"),
              URL(fileURLWithPath: home).resolvingSymlinksInPath().path == fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Isolated home required") }
        try PiRuntime.prepareDirectories()
        let root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let output = root.appendingPathComponent("Artifacts/cuet-duet")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let ext = PiRuntime.home.appendingPathComponent("agent/extensions")
        try fm.createDirectory(at: ext, withIntermediateDirectories: true)
        let provider = try String(contentsOf: root.appendingPathComponent("Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"), encoding: .utf8)
        let fixture = provider
            .replacingOccurrences(of: "export default function(pi) {", with: #"""
                export default function(pi) {
                  let hasCuetIdentity = false;
                  pi.on("before_agent_start", event => {
                    hasCuetIdentity = event.systemPrompt?.includes("你是 Cuet，Plaude 的桌面助手，也叫小 C。") === true;
                  });
                """#)
            .replacingOccurrences(of: #""Offline test response""#, with: #"hasCuetIdentity || process.env.PLAUDE_CUET === "1" ? "Unexpected Cuet hijack" : input.includes("原生语音第一轮") !== (String(context.systemPrompt)+input).includes("不用 emoji") ? "Wrong voice style" : "Original Duet Pi reply""#)
            .replacingOccurrences(of: "const tool=!retry", with: #"""
                const weekly=context.messages.at(-1)?.role==="user" && input.includes("fixture-weekly")
                const tool=weekly || !retry
                """#)
            .replacingOccurrences(of: #"name:"read",arguments:{path:"fixture.txt"}"#,
                with: #"name:"cuet_schedule",arguments:{request:"总结日程",frequency:"weekdays",hour:8,minute:0}"#)
        try fixture.write(to: ext.appendingPathComponent("offline.ts"), atomically: true, encoding: .utf8)
        try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(to: PiRuntime.home.appendingPathComponent("agent/settings.json"), atomically: true, encoding: .utf8)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = PiRuntime.root.appendingPathComponent("probe.json")
        defaults.set("en-US", forKey: "interfaceLocale")
        defaults.set(true, forKey: "independentRuntimeV1")
        let reserved = UUID().uuidString
        let blank = SessionMetadata(mode: .duet, cwd: PiRuntime.workspace.path,
                                    dot: .init(profile: defaults.string(forKey: "profile") ?? "default", channelID: "main"))
        try JSONEncoder().encode([reserved: blank]).write(to: index)
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        func check(_ ok: Bool, _ label: String) throws {
            if !ok { throw RPCError(label + " " + (store.error ?? "")) }
        }
        var populated = blank
        populated.messageCount = 1
        try check(!populated.isUnsubmittedDuetSession, "A populated channel could be discarded")
        populated = blank
        populated.title = "保留频道"
        try check(!populated.isUnsubmittedDuetSession, "A named channel could be discarded")
        populated = blank
        populated.messageTimes = [1]
        try check(!populated.isUnsubmittedDuetSession, "A channel with message timestamps could be discarded")
        let assistant = PlaudeAssistant(profile: store.profile, window: nil, openMain: {})
        store.bindCuet(assistant, openMain: {})
        try await store.client.start(executable: PiRuntime.executable)
        store.isConnected = true
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 1280, height: 760), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func wait(_ name: String, until ready: () -> Bool) async throws {
            for _ in 0..<150 {
                if ready() { return }
                try await Task.sleep(for: .milliseconds(30))
            }
            throw RPCError("Timeout: " + name)
        }
        try check(store.sessionRecords[reserved]?.isUnsubmittedDuetSession == true, "Missing empty reservation fixture")
        assistant.showWorkspace()
        await store.openSession(.init(id: reserved, title: "", cwd: blank.cwd, updatedAt: ""))
        try await wait("recover journal-less Duet channel") { !store.isLoading && store.sessionRecords[reserved] == nil }
        try check(store.sessionID == nil && store.error == nil, "Reserved ID blocked first send")
        try check(store.mode == .duet && !assistant.presented, "Expected Duet with no extra chat sheet")
        store.duetTaskDraft.text = "准备明天的任务"
        let only = PiriFloatingReply(id: UUID(), question: "只有通话", answer: "来自 Cuet",
            cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        try check(assistant.record(only, origin: CuetOrigin(channel: "main", turns: 0, profile: store.profile)), "Missing local call")
        try check(assistant.hasMessages("main") && store.showDotCallHistory(), "Channel call history could not open")
        store.requestCuetDeletion(channel: "main")
        guard let clear = store.confirmation else { throw RPCError("Missing local deletion confirmation") }
        try check(await store.confirmAction(id: clear.id.uuidString, value: ""), "Could not clear local channel")
        try check(!assistant.hasMessages("main") && store.sessionID == nil && store.duetTaskDraft.text == "准备明天的任务",
                  "Created a journal or lost the task draft")
        store.closeDotCallHistory()
        store.draft = "原 Duet 频道的问题"
        await store.send()
        try check(store.currentModelID == "fixture:test", "Expected native Pi selection")
        let rows = store.codeConversationSnapshot().transcript.items
        if rows.last?.text != "Original Duet Pi reply" {
            let entries = fm.enumerator(at: PiRuntime.sessions, includingPropertiesForKeys: nil)
            while let file = entries?.nextObject() as? URL {
                guard file.pathExtension == "jsonl", let journal = try? String(contentsOf: file, encoding: .utf8) else { continue }
                for line in journal.split(separator: "\n") {
                    guard let entry = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                          let message = entry["message"] as? [String: Any],
                          let error = message["errorMessage"] as? String else { continue }
                    fputs("Offline Pi fixture: \(error)\n", stderr)
                }
            }
        }
        try check(rows.last?.text == "Original Duet Pi reply", "Channel did not use original Duet Pi " + rows.map { String($0.text.prefix(90)) }.joined(separator: " / "))
        let reply = PiriFloatingReply(id: UUID(), question: "Cuet 的独立问题", answer: "Cuet 转入频道的回复",
                                      cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        var origin = CuetOrigin(channel: "main", turns: 1, profile: store.profile)
        origin.conversationID = UUID()
        try check(assistant.record(reply, origin: origin), "Could not link floating reply into Duet")
        let next = PiriFloatingReply(id: UUID(), question: "那后天呢？", answer: "第二次追问的回复",
                                     cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        try check(assistant.record(next, origin: origin), "Lost Cuet follow-up")
        try check(store.codeConversationSnapshot().transcript.items.map(\.text) == rows.map(\.text),
                  "Cuet became editable Pi messages")
        try check(!store.transcript.items.contains(where: { $0.text == reply.answer }), "Cuet link polluted the native Pi transcript")
        try check(store.conversationVoice == nil && store.botVoice == nil, "Link unexpectedly opened a native call")
        try check(store.duetTaskDraft.text == "准备明天的任务", "Lost task draft")
        store.draft = "下次聊"
        assistant.showWorkspace()
        try check(store.draft == "下次聊", "Lost channel draft")
        try check(store.dotTasks.isEmpty, "Unexpected second task")
        let mic = ChannelMic(), speaker = ChannelSpeaker()
        let voice = Plaude.VoiceInput(requestMicrophone: { true }, makeSession: { mic })
        store.makeConversationVoice = { ConversationVoiceController(store: $0, voice: voice, output: speaker) }
        store.startConversationVoice()
        try await wait("Duet call") { store.conversationVoice?.started != nil && mic.continuous }
        let firstRevision = voice.captureRevision
        let retired = mic.onUtterance
        mic.onError?("输入设备断流")
        try await wait("Duet rearmed continuous capture") {
            voice.phase == .listening && voice.captureRevision > firstRevision && voice.error == nil
        }
        retired?("过期回调")
        store.setInterfaceLocale("zh-CN")
        let phrase = "原生语音第一轮"
        mic.onSpeechStart?()
        mic.onPartial?("原生语音")
        mic.onEndpoint?()
        mic.onUtterance?(phrase)
        try await wait("Duet voice result") { !store.busy && store.transcript.items.last?.kind == .assistant &&
            store.transcript.items.contains { $0.text == phrase } }
        try check(store.transcript.items.last?.text == "Original Duet Pi reply", "Duet speech prompt scope mismatch")
        try check(!store.transcript.items.contains { $0.text == "过期回调" }, "Retired microphone submitted text")
        guard let session = store.sessionID, let spoken = store.transcript.items.first(where: { $0.text == phrase }) else {
            throw RPCError("Missing spoken input")
        }
        func validateRecords(live: Bool) throws {
            let data = store.conversationCallProjection(mode: .duet, session: session, items: store.transcript.items)
            let duet = data.records.first { $0["source"] as? String == "duet" }
            try check(data.records.count == 1 && duet != nil, "Channel Cuet turns leaked into a Duet session")
            try check(duet != nil && (duet?["endedAt"] is NSNull) == live && data.suppressed.contains(spoken.id) &&
                      !data.suppressed.contains(rows[0].id), "Incorrect Duet voice visibility")
        }
        try validateRecords(live: true)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func verify(_ script: String, image: String? = nil) async throws {
            for _ in 0..<90 {
                for web in descendants(host).compactMap({ $0 as? WKWebView }) where !web.isHiddenOrHasHiddenAncestor {
                    let js = "(()=>{const root=document.querySelector('[data-session=\"\(store.sessionID ?? "pending")\"]');if(!root)return false;\(script)})()"
                    guard (try? await web.evaluateJavaScript(js)) as? Bool == true else { continue }
                    if image == "records-selection", #available(macOS 14.4, *) {
                        window.makeFirstResponder(web)
                        try await Task.sleep(for: .milliseconds(220))
                        let content = try await SCShareableContent.currentProcess
                        guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else {
                            throw RPCError("Missing fixture window")
                        }
                        let filter = SCContentFilter(desktopIndependentWindow: source)
                        let config = SCStreamConfiguration()
                        config.width = Int(filter.contentRect.width * 2)
                        config.height = Int(filter.contentRect.height * 2)
                        config.showsCursor = false
                        let shot = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                        let rect = web.convert(web.bounds, to: nil)
                        let frame = CGRect(x: rect.minX * 2, y: CGFloat(shot.height) - rect.maxY * 2, width: rect.width * 2, height: rect.height * 2)
                        guard let part = shot.cropping(to: frame) else { throw RPCError("Missing selected range") }
                        try NSBitmapImageRep(cgImage: part).representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("records-selection.png"))
                    } else if let image {
                        try await Task.sleep(for: .milliseconds(420))
                        let snap = try await web.takeSnapshot(configuration: nil)
                        guard let tiff = snap.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { throw RPCError("Missing WK snapshot") }
                        try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(image+".png"))
                    }
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw RPCError("Transcript mismatch " + script)
        }
        let folded = "const nodes=[...root.querySelectorAll('[data-voice-call-toggle]')];return nodes.length===1 && nodes[0].getAttribute('aria-expanded')==='false' && root.querySelectorAll('.duet-record-rail').length===1 && root.innerText.includes('原 Duet 频道的问题') && !root.innerText.includes('原生语音第一轮') && !root.querySelector('[data-source=cuet]')"
        try await verify(folded, image: "records-live")
        store.conversationVoice?.end()
        try validateRecords(live: false)
        try await verify(folded, image: "records")
        try await verify("root.querySelector('[data-source=duet] button').click();return true")
        try await verify("return root.querySelectorAll('[data-source=duet] [data-speaker]').length===2 && root.innerText.includes('原生语音第一轮')", image: "records-expanded")
        let history = store.transcript.items
        store.openDotChannel(.main)
        try check(store.sessionID == nil, "Channel history did not get a separate surface")
        try check(store.conversationCallProjection(mode: .duet, session: "pending", items: []).records.isEmpty,
                  "Standalone Cuet calls appeared in the landing transcript")
        let archived = assistant.conversationRecords(channel: "main", native: [])
        let record = archived.first
        try check(archived.count == 1 && (record?["transcript"] as? [[String: Any]])?.count == 4,
                  "Cuet turns were not retained together in call history")
        guard let recordID = record?["id"] as? String,
              store.showDotCallHistory(channelID: "main", focusID: recordID) else { throw RPCError("Call history could not open") }
        store.requestCuetDeletion(channel: "main", record: recordID)
        try await wait("Confirm deletion") { store.confirmation != nil }
        store.cancelConfirmation()
        try check(assistant.hasMessages("main"), "Cancel removed call")
        store.requestCuetDeletion(channel: "main", record: recordID)
        try await wait("Confirm again") { store.confirmation != nil }
        guard let deletion = store.confirmation else { throw RPCError("Call deletion not confirmed") }
        try check(await store.confirmAction(id: deletion.id.uuidString, value: ""), "Deletion failed")
        try check(!assistant.hasMessages("main"), "Cuet call deletion not confirmed")
        store.openDotConversation(session)
        try await wait("Reopen Duet session") { store.sessionID == session && !store.isLoading }
        try check(history == store.transcript.items, "Deleting a Cuet call changed the native transcript")
        print("PASS Cuet only channel, per-call deletion, cancellation and Duet history isolation")
        let retryCount = voice.captureRevision
        mic.onError?("已挂断")
        try await Task.sleep(for: .milliseconds(80))
        try check(!voice.active && voice.captureRevision == retryCount, "Ended call reopened its input")
        store.setInterfaceLocale("en-US")
        let wrongOwner = await assistant.duetAction?(.task("不可投递的任务"), CuetOrigin(channel: "main", profile: "other-owner"))
        try check(wrongOwner == false, "Wrong profile admitted a Duet task")
        let target = CuetOrigin(channel: "main", profile: store.profile)
        let opened = await assistant.duetAction?(.open, target)
        try check(opened == true, "Unable to open Cuet's originating Duet channel")
        let chatted = await assistant.duetAction?(.chat("由 Cuet 交给 Duet 的原生对话"), target)
        try check(chatted == true && store.transcript.items.contains { $0.text == "由 Cuet 交给 Duet 的原生对话" }, "Cuet did not send to the original Duet Pi lane")
        store.startConversationVoice()
        try await wait("Duet second call") { store.conversationVoice?.started != nil && mic.continuous && voice.active }
        for utterance in ["原生语音第一轮补充", "原生语音第一轮追问"] {
            mic.onSpeechStart?()
            mic.onPartial?(utterance)
            mic.onEndpoint?()
            mic.onUtterance?(utterance)
            try await wait("Follow-up over the same microphone") { !store.busy && store.transcript.items.last?.kind == .assistant &&
                store.transcript.items.contains { $0.text == utterance } }
            try check(voice.active, "Lost continuous capture after follow-up")
        }
        store.conversationVoice?.end()
        print("PASS Duet continuous voice turns in the original channel")
        store.draft = "fixture-weekly 每个工作日早上八点总结日程"
        await store.send()
        try await wait("Weekday cron admission from Duet Pi") {
            store.potsJobs.contains { $0.target == "main" && $0.cron == "0 8 * * 1-5" }
        }
        store.draft = "下次聊"
        print("PASS Duet Pi RPC → cuet_schedule → real Pots weekday admission")
        let jobID = UUID()
        let scheduled = await assistant.duetAction?(.task("离线探针：列出两个本地示例", id: jobID), target)
        try await wait("Job identity") { store.potsJobs.contains { $0.id == jobID.uuidString && $0.target == "main" } }
        try check(scheduled == true && store.dot.panelOpen && store.dot.panel == .tasks, "Native Duet task was not acknowledged: " + (store.potsError ?? ""))
        try check(store.draft == "下次聊" && store.duetTaskDraft.text == "准备明天的任务", "Cuet task replaced a draft")
        // Render the actual shared window, including the Plaude language menu
        // and Cuet mark. Never read the clipboard, click or record audio.
        let cuet = PiriController(settings: .shared)
        let candidate = PiriGestureCandidatePanel(controller: cuet, openSettings: {})
        candidate.setBackdropOverride(.frostedLight)
        let screen = NSScreen.main!.visibleFrame
        var valid: (() -> Bool)?
        let anchor = CGRect(x: screen.midX - 50, y: screen.midY, width: 100, height: 18)
        candidate.present(attachment: .quote("彻底重构设置"), anchor: anchor, actions: { current, ask in
            valid = current
            let context = CuetSelectionContext(text: "彻底重构设置", callOnly: false, valid: current,
                                               ask: ask, copy: { false }, close: {})
            return AnyView(ClawdSelectionToolbar(store: store, preferences: prefs, selection: context) { _, _ in })
        }, voice: {}, attach: {}, close: {})
        try check((candidate.interactionFrame?.width ?? .infinity) <= 184, "Shared toolbar is crowded")
        let preview = PiriFloatingReply(id: UUID(), question: "这句话是什么意思？",
            answer: "“彻底重构设置”是说，重新梳理设置的结构和交互，包括每个选项放在哪里、如何生效。",
            cards: [], activities: [], attachment: nil, showsMusicControls: false, isComplete: true)
        candidate.showConversation(.reply(.init(turn: 1, question: preview.question, answer: preview.answer,
            activity: nil, activities: [], showsMusicControls: false)), expandableReply: preview)
        try await Task.sleep(for: .milliseconds(850))
        try check(candidate.interactionFrames.count == 2 && valid?() == true && !candidate.canBecomeKey, "Combined selection window was not ready")
        if let view = candidate.contentView {
            let visible = candidate.interactionFrames.reduce(CGRect.null) { $0.union($1) }.insetBy(dx: -10, dy: -10)
            let rect = view.convert(candidate.convertFromScreen(visible), from: nil).integral.intersection(view.bounds)
            guard let rep = view.bitmapImageRepForCachingDisplay(in: rect) else { throw RPCError("Missing selection render") }
            view.cacheDisplay(in: rect, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("selection.png"))
        }
        candidate.dismiss(immediately: true)
        try check(valid?() == false, "Selection action survived dismissal")
        assistant.showSettings()
        try await wait("embedded Plaude settings") { store.showSettings && store.settingsDestination == "cuet" && assistant.presented }
        try check(window.attachedSheet == nil, "Cuet opened an independent settings sheet")
        try await Task.sleep(for: .milliseconds(500))
        host.layoutSubtreeIfNeeded()
        if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("settings.png"))
        }
        store.setInterfaceLocale("zh-CN")
        try await Task.sleep(for: .milliseconds(350))
        func findTab(_ root: NSObject, _ title: String) -> NSObject? {
            func read(_ key: String) -> Any? {
                root.responds(to: NSSelectorFromString(key)) ? root.value(forKey: key) : nil
            }
            if read("accessibilityLabel") as? String == title, root.responds(to: NSSelectorFromString("accessibilityPerformPress")) {
                return root
            }
            for child in (read("accessibilityChildren") ?? root.accessibilityAttributeValue(.children)) as? [NSObject] ?? [] {
                if let tab = findTab(child, title) { return tab }
            }
            return nil
        }
        for (name, title) in [("settings-zh", "互动"), ("voice-zh", "语音"), ("feedback-zh", "反馈"),
                              ("model-zh", "模型"), ("access-zh", "权限")] {
            guard let tab = findTab(window, title), (tab as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Missing Cuet settings tab: " + title)
            }
            if name == "model-zh" {
                try await wait("Cuet model settings use the real Pi registry") {
                    store.cuetPiModelChoices.contains { $0.id == "fixture:test" }
                }
            }
            try await Task.sleep(for: .milliseconds(360))
            host.layoutSubtreeIfNeeded()
            guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw RPCError("Missing settings surface") }
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        store.showSettings = false
        try await wait("embedded Cuet settings disappear") { !assistant.presented }
        print("PASS independent Cuet link, original Duet Pi reply and call isolation, native Duet task acknowledgement, draft preservation, embedded Plaude settings")
    }
}

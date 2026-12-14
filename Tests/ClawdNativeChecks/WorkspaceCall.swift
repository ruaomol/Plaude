import AppKit
import SwiftUI
import WebKit
import ImageIO
import ScreenCaptureKit
import PiKit
@testable import Plaude

@MainActor private final class ChannelMic: DictationSession {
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

@main struct WorkspaceCallChecks {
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
        let output = root.appendingPathComponent("Artifacts/workspace-call")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let ext = PiRuntime.home.appendingPathComponent("agent/extensions")
        try fm.createDirectory(at: ext, withIntermediateDirectories: true)
        try fm.copyItem(at: root.appendingPathComponent("Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"),
                        to: ext.appendingPathComponent("offline.ts"))
        try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(to: PiRuntime.home.appendingPathComponent("agent/settings.json"), atomically: true, encoding: .utf8)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = PiRuntime.root.appendingPathComponent("probe.json")
        defaults.set("zh-Hans", forKey: "interfaceLocale")
        defaults.set(true, forKey: "independentRuntimeV1")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        func check(_ ok: Bool, _ label: String) throws {
            if !ok { throw RPCError(label + " " + (store.error ?? "")) }
        }
        try await store.client.start(executable: PiRuntime.executable)
        store.isConnected = true
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = true; prefs.desktopClawdDetached = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        prefs.appearance = "light"
        let mic = ChannelMic(), speaker = ChannelSpeaker()
        let desktop = DesktopClawdController(store: store, preferences: prefs, defaults: defaults, pointerLocation: { .zero }, observeCompanionClicks: { _ in nil })
        defer { desktop.stop() }
        store.makeConversationVoice = {
            ConversationVoiceController(store: $0, voice: VoiceInput(requestMicrophone: { true }, makeSession: { mic }), output: speaker)
        }
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 50, y: 50, width: 1060, height: 700), styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .aqua); window.acceptsMouseMovedEvents = true
        // Occluded WK views pause their transition clock, including the
        // disclosure being checked here. Never activate the user's desktop.
        window.level = .floating
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        func capture(_ name: String, settle: Int = 480) async throws {
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(settle))
            guard #available(macOS 14.4, *) else { return }
            let content = try await SCShareableContent.currentProcess
            guard let source = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else { throw RPCError("Missing fixture window") }
            let filter = SCContentFilter(desktopIndependentWindow: source)
            let config = SCStreamConfiguration()
            config.includeChildWindows = true
            config.width = Int(filter.contentRect.width); config.height = Int(filter.contentRect.height); config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func wait(_ label: String, _ check: () -> Bool) async throws {
            for _ in 0..<220 { if check() { return }; try await Task.sleep(for: .milliseconds(35)) }
            throw RPCError("Timed out " + label + " " + (store.error ?? ""))
        }
        func verifyThread(_ session: String, _ script: String) async throws {
            for _ in 0..<95 {
                for web in descendants(host).compactMap({ $0 as? WKWebView }) where !web.isHiddenOrHasHiddenAncestor {
                    let js = "(()=>{const root=document.querySelector('[data-session=\"\(session)\"]');if(!root)return false;\(script)})()"
                    if (try? await web.evaluateJavaScript(js)) as? Bool == true { return }
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw RPCError("Transcript mismatch: " + script)
        }
        func value(_ node: NSObject, _ key: String) -> Any? {
            node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil
        }
        func control(_ id: String, in root: Any) -> NSObject? {
            guard let node = root as? NSObject else { return nil }
            if value(node, "accessibilityIdentifier") as? String == id { return node }
            let children = (value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any] ?? []
            for child in children { if let result = control(id, in: child) { return result } }
            return nil
        }
        func press(_ id: String, settle: Int = 160) async throws {
            func target() -> NSObject? {
                if let node = control(id, in: host) { return node }
                for panel in NSApp.windows where panel.isVisible && panel !== window {
                    if let view = panel.contentView, let node = control(id, in: view) { return node }
                }
                return nil
            }
            try await wait(id) { target() != nil }
            guard let node = target(), (node as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Could not press " + id)
            }
            try await Task.sleep(for: .milliseconds(settle))
        }
        func editor() -> ComposerTextView? { descendants(host).compactMap { $0 as? ComposerTextView }.first }
        func pet() -> DesktopClawdArtwork? {
            guard let actor = NSApp.windows.first(where: { $0.identifier?.rawValue == "PlaudeDesktopClawd" && $0.isVisible }),
                  let root = actor.contentView, actor.parent === window else { return nil }
            return descendants(root).compactMap { $0 as? DesktopClawdArtwork }.first
        }
        store.isDictating = true
        store.startConversationVoice()
        try check(store.conversationVoice == nil, "Opened over dictation")
        store.isDictating = false
        try await wait("chat editor") { editor() != nil }
        func markFrame(_ id: String) throws -> CGRect {
            guard let item = control(id, in: host), let frame = value(item, "accessibilityFrame") as? NSValue else {
                throw RPCError("No mark " + id)
            }
            return frame.rectValue
        }
        try await capture("chat-home")
        try check(store.showsConversationHome && control("workspace.call.start", in: host) == nil &&
                  control("duet.call.mark", in: host) == nil && control("duet.call.island", in: host) == nil,
                  "Idle call UI on Chat home")
        try await press("composer.primary.call", settle: 30)
        try await capture("chat-starting", settle: 0)
        guard let chat = store.conversationVoice else { throw RPCError("missing Chat call") }
        try await wait("chat mic") { mic.continuous && chat.started != nil }
        try check(store.sessionID != nil && chat.session == store.sessionID && !store.showsConversationHome && store.transcript.items.isEmpty && !desktop.inCall && !store.companionInCall && editor() != nil, "Chat did not enter a blank working session")
        try await capture("chat-call")
        let active = try markFrame("duet.call.mark")
        try check(active.width == 52 && window.frame.contains(active) && control("duet.call.size", in: host) == nil,
                  "Invalid Chat mark or old resize button")
        try await press("duet.call.captions")
        try await press("duet.call.sound")
        try check(chat.quiet && chat.captions, "Sound and captions")
        try await press("duet.call.sound")
        store.draft = "保留这份草稿"
        let file = PiRuntime.root.appendingPathComponent("private-draft.txt")
        try Data("draft-only".utf8).write(to: file)
        store.attachments = [Attachment(url: file, block: .object(["type":.string("text"),"text":.string("draft-only")]))]
        try check(store.addComposerQuote("pending-quote", source: "user"), "Add pending quote")
        mic.onSpeechStart?()
        mic.onPartial?("查看项目进展")
        try check(control("duet.call.end", in: host) != nil, "Chat hid phone controls")
        try await capture("chat-caption")
        mic.onEndpoint?()
        mic.onUtterance?("你 fast fixture 1024")
        try await wait("chat voice in Pi") { !store.busy && chat.speaking && !speaker.lines.isEmpty }
        guard let session = store.sessionID else { throw RPCError("Voice did not create a session") }
        let agent = PiRuntime.home.appendingPathComponent("agent")
        let submitted = try String(contentsOf: agent.appendingPathComponent("prompt-1024"), encoding: .utf8)
        try check(chat.session == session && chat.current && !store.isCompanionSession(session) &&
                  !submitted.contains("draft-only") && !submitted.contains("pending-quote") &&
                  store.composerQuotes.first?.text == "pending-quote" && store.draft == "保留这份草稿" && store.attachments.first?.url == file,
                  "Voice borrowed or lost draft, file, quote or owner")
        try check(store.client.validateDesktopTurn?(session, chat.lifetime) != true, "Unexpected desktop scope")
        let old = mic.onUtterance
        try await press("duet.call.mute")
        old?("stale mute")
        try check(chat.muted && !chat.voice.active, "Mute")
        try await press("duet.call.mute")
        try await wait("Unmute") { chat.voice.phase == .listening }
        let before = mic.onUtterance
        store.permissions = [.init(rpcID: .string("approval"), params: .object([:]))]
        try await wait("Permission") { chat.decision && !chat.voice.active }
        before?("stale approval")
        try check(store.permissions.count == 1, "Automatic approval")
        store.permissions = []
        try await wait("After permission") { chat.voice.phase == .listening }
        let otherWindows = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        try await press("duet.call.mark", settle: 25)
        try await capture("chat-folding", settle: 0)
        try await capture("chat-folded")
        let folded = try markFrame("duet.call.mark")
        try check(chat.controlsCollapsed && chat.current && chat.voice.active && active == folded &&
                  control("duet.call.end", in: host) == nil && control("duet.call.caption", in: host) == nil &&
                  Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber)).isSubset(of: otherWindows),
                  "Collapse moved the mark, left controls, stopped capture or created another window")
        try await press("duet.call.mark", settle: 30)
        try await capture("chat-opening", settle: 0)
        try await capture("chat-restored")
        let restored = try markFrame("duet.call.mark")
        try check(!chat.controlsCollapsed && chat.current && active == restored && chat.captions &&
                  control("duet.call.end", in: host) != nil && store.draft == "保留这份草稿", "Restore")
        // Dispatch to this fixture only. A valid AX press alone would miss a
        // window drag view intercepting a click on the folded artwork.
        let point = window.convertPoint(fromScreen: NSPoint(x: restored.midX, y: restored.midY))
        for i in 0..<4 {
            let target = host.hitTest(host.convert(point, from: nil))
            try check(target != nil && !(target is WindowDragArea.DragView), "Mark hit window drag area")
            for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
                let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: i + 1, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
                window.sendEvent(event)
            }
            try await wait("Click on mark \(i)") { chat.controlsCollapsed == (i % 2 == 0) }
            try await Task.sleep(for: .milliseconds(40))
        }
        try await wait("Rapid toggle") { !chat.controlsCollapsed && control("duet.call.end", in: host) != nil }
        let original = host.bounds.size
        window.setContentSize(.init(width: 628, height: 620))
        try await capture("chat-narrow")
        let last = try markFrame("duet.call.end")
        let first = try markFrame("duet.call.mute")
        try check(window.frame.contains(first) && window.frame.contains(last) && first.maxX < last.minX, "Control outside chat")
        window.setContentSize(original)
        store.draft = "继续工作"
        store.attachments = []
        store.quoteDrafts[session] = []
        try await wait("Typed composer ready") { store.canSend && editor()?.string == "继续工作" }
        await store.send()
        try check(store.sessionID == session && chat.current && store.draft.isEmpty &&
                  store.transcript.items.last(where: { $0.kind == .user })?.text == "继续工作", "Typed turn during call")
        try await verifyThread(session, "return root.innerText.includes('继续工作')&&!root.innerText.includes('fixture 1024')&&!root.querySelector('[data-call-record]')&&root.querySelectorAll('[data-turn-id]').length===1;")
        try await press("duet.call.end", settle: 25)
        try await capture("chat-ending", settle: 0)
        try await verifyThread(session, "return root.querySelectorAll('[data-call-record]').length===1&&!root.querySelector('.duet-record')&&!root.innerText.includes('fixture 1024')&&root.innerText.includes('继续工作');")
        try await capture("chat-receipt")
        try check(control("duet.call.mark", in: host) == nil && control("duet.call.end", in: host) == nil, "Chat call persisted after hangup")
        try await verifyThread(session, "const button=root.querySelector('[data-voice-call-toggle]');if(!button)return false;button.click();return true;")
        try await verifyThread(session, "const card=root.querySelector('[data-call-record]');return card.innerText.includes('fixture 1024')&&!card.innerText.includes('继续工作')&&card.querySelectorAll('[data-speaker]').length===2;")
        func checkBubble() async throws {
            try await verifyThread(session, """
                const bubble=root.querySelector('[data-call-record] [data-speaker=user]');
                if(!bubble)return false;
                const style=getComputedStyle(bubble);
                const canvas=document.createElement('canvas').getContext('2d');
                canvas.fillStyle=style.backgroundColor;canvas.fillRect(0,0,1,1);
                const [r,g,b,a]=canvas.getImageData(0,0,1,1).data;
                return r>g&&g>=b&&a>200&&style.color===getComputedStyle(root.querySelector('.user-bubble')).color;
                """)
        }
        func checkSelection(_ session: String, dark: Bool) async throws {
            try await verifyThread(session, """
                const target=root.querySelector('[data-call-record]');
                if(!target)return false;
                const style=getComputedStyle(target);
                const tint=style.getPropertyValue('--plaude-text-selection').trim();
                return tint==='\(dark ? "#d9775757" : "#c6613f3d")';
                """)
        }
        func selectText(_ on: Bool) async throws {
            if !on {
                try await verifyThread(session, "getSelection().removeAllRanges();return getSelection().isCollapsed;")
                return
            }
            try await verifyThread(session, """
                const message=root.querySelector('[data-call-record] [data-speaker=user]');
                const range=document.createRange();
                range.selectNodeContents(message);
                const selection=getSelection();
                selection.removeAllRanges();selection.addRange(range);
                return selection.toString().includes('fixture 1024');
                """)
        }
        try await checkSelection(session, dark: false)
        try await capture("chat-expanded")
        try await checkBubble()
        prefs.appearance = "dark"
        window.appearance = NSAppearance(named: .darkAqua)
        try await verifyThread(session, "return document.documentElement.dataset.mode==='dark';")
        try await checkBubble()
        try await capture("chat-expanded-dark")
        try await checkSelection(session, dark: true)
        try await selectText(true)
        try await capture("chat-selection-dark", settle: 150)
        try await selectText(false)
        prefs.appearance = "light"
        window.appearance = NSAppearance(named: .aqua)
        try await press("workspace.call.start")
        try await wait("Rejoin Chat") { store.conversationVoice?.started != nil && store.sessionID == session }
        let stale = mic.onUtterance
        store.switchMode(.code)
        stale?("stale mode")
        try check(store.conversationVoice == nil && !chat.active, "Mode change")
        try await wait("Code home") { store.mode == .code && store.sessionID == nil && editor() != nil && !store.busy }
        try await Task.sleep(for: .milliseconds(420))
        store.draft = "尚未提交的改动"
        try await press("workspace.call.start")
        guard let code = store.conversationVoice else { throw RPCError("No Code call") }
        try await wait("Code dock picks up phone") { code.started != nil && pet()?.displayedAsset == "clawd-call-listening.svg" }
        try check(store.sessionID != nil && code.session == store.sessionID && !store.showsConversationHome &&
                  store.transcript.items.isEmpty && store.draft == "尚未提交的改动", "Code stayed on home or sent draft")
        try await capture("code-call")
        mic.onSpeechStart?()
        mic.onUtterance?("你 fixture 2025")
        let release = agent.appendingPathComponent("release-2025")
        defer { try? Data().write(to: release) }
        try await wait("Code task started") { store.isRunning && fm.fileExists(atPath: agent.appendingPathComponent("prompt-2025").path) }
        guard let codeSession = store.sessionID else { throw RPCError("No Code session") }
        try await wait("Code working pose") { pet()?.displayedAsset == "clawd-call-working.svg" }
        try check(control("code.call.end", in: host) != nil && control("duet.call.island", in: host) == nil &&
                  control("duet.call.size", in: host) == nil, "Code should use only the card stack")
        try await capture("code-working")
        mic.onSpeechStart?()
        mic.onUtterance?("补充一份测试报告")
        try await wait("Pi steering") { store.transcript.items.last(where: { $0.kind == .user })?.text == "补充一份测试报告" }
        try await Task.sleep(for: .milliseconds(300))
        try check(store.isRunning && !store.isCancelling && store.draft == "尚未提交的改动" && store.error == nil && code.current &&
                  store.sessionID == codeSession && !store.transcript.items.contains(where: { $0.text.hasPrefix("stale") }), "Voice cancelled or replaced Code work")
        try await press("code.call.end")
        try check(store.conversationVoice == nil && !code.voice.active && store.isRunning && !store.isCancelling, "Hangup aborted work")
        try await press("workspace.call.start")
        try await wait("Connect during work") { store.conversationVoice?.started != nil && store.isRunning }
        try Data().write(to: release)
        try await wait("Task settles") { !store.busy }
        try check(store.lastStopReason == "end_turn" && store.sessionID == codeSession && store.draft == "尚未提交的改动" &&
                  store.transcript.items.contains(where: { $0.text == "补充一份测试报告" }), "Steered work did not finish")
        try check(store.workspaceCompletions.isEmpty, "Spurious task completion")
        guard let rejoined = store.conversationVoice else { throw RPCError("Missing rejoined call") }
        try await wait("Independent deck") { store.codeCallDeck === rejoined && control("code.call.history", in: host) != nil }
        try check(rejoined.current && rejoined.voice.active && !store.showCodeEnvironment, "Code altered context panels")
        try await capture("code-call-stack")
        try await press("code.call.history")
        store.showCodeEnvironment = true
        try await capture("code-call-stack-context")
        try await press("code.call.mute")
        try check(rejoined.muted && store.showCodeEnvironment, "Muted call changed context")
        try await press("code.call.mute")
        try await press("code.call.history")
        try check(rejoined.current && store.codeCallDeck === rejoined && store.showCodeEnvironment, "Deck affected tools")
        store.showCodeEnvironment = false
        prefs.appearance = "dark"
        window.appearance = NSAppearance(named: .darkAqua)
        store.setSidebarVisible(false)
        window.setContentSize(CGSize(width: 580, height: 550))
        try await Task.sleep(for: .milliseconds(450))
        try await capture("code-narrow")
        try await verifyThread(codeSession, "return !root.querySelector('[data-turn-id]') && root.querySelectorAll('[data-call-record]').length===1;")
        guard store.workspace.hasPrefix(FileManager.default.homeDirectoryForCurrentUser.path) else { throw RPCError("Expected isolated workspace") }
        try Data("workspace test".utf8).write(to:URL(fileURLWithPath:store.workspace).appendingPathComponent("fixture.txt"))
        mic.onSpeechStart?()
        mic.onUtterance?("读取测试文件 use-read")
        try await wait("Read notice") { !store.busy && store.workspaceCompletions.first?.session == codeSession }
        guard let notice = store.workspaceCompletions.first else { throw RPCError("Missing completion") }
        try await capture("code-completion")
        try await press("code.call.history")
        try await press("code.call.options")
        try await press("duet.call.captions")
        try await press("code.call.options")
        try check(rejoined.captions && !rejoined.caption.isEmpty, "Missing Code caption")
        try await capture("code-completion-expanded")
        let deckFrame = try markFrame("code.call.deck")
        let noticeFrame = try markFrame("pots.attention.open." + notice.token)
        try check(deckFrame.height > 135 && !deckFrame.intersects(noticeFrame),
                  "Completion covers Code controls or history: \(deckFrame) / \(noticeFrame)")
        try await press("pots.attention.open." + notice.token)
        try check(store.workspaceCompletions.isEmpty && rejoined.current && store.draft == "尚未提交的改动", "Opening notice disrupted call")
        try await press("code.call.end")
        try await verifyThread(codeSession, "return root.querySelectorAll('[data-call-record]').length===2&&!root.querySelector('.duet-record')&&!root.innerText.includes('fixture 2025')&&!root.innerText.includes('补充一份测试报告');")
        try await checkSelection(codeSession, dark: prefs.appearance == "dark")
        try await wait("Actor left phone pose") { pet()?.displayedAsset.hasPrefix("clawd-call-") == false }
        try check(!prefs.desktopClawdDetached && !store.companionInCall, "Phone changed desktop preference")
        print("PASS: Chat header island and independent Code call cards, controls, history, context panel coexistence, completion notice, captions, no idle mark or floating window, in-place fold/restore, rapid pointer clicks, native Pi speech and steer, hangup during work, draft/file/quote isolation, approval pause, stale capture rejection, Code dock poses")
    }
}

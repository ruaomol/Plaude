import AppKit
import Combine
import PiKit
@testable import Plaude

@MainActor private final class HandoffMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?, onError: ((String) -> Void)?, onStatus: ((String) -> Void)?, onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?, onSpeechStart: (() -> Void)?, onEndpoint: (() -> Void)?
    func start() { onStatus?("正在听写…") }
    func cancel() {}
    func finish() async -> String { "" }
}

@main struct CompanionHandoffChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: "Artifacts/companion-handoff-fix")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "plaude.handoff." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = folder.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame " + suite)
            try? FileManager.default.removeItem(at: index)
        }
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.motion = "system"; prefs.clawdSounds = false; prefs.clawdVoice = false; prefs.clawdCallTopics = false
        var prompts = 0, serial = 0, failSetup = false, pauseBegin = false, pauseSetup = false
        var beginGate: CheckedContinuation<JSON, Never>?, setupGate: CheckedContinuation<JSON, Never>?
        var setupMedia: [String] = []
        let transport = ClawdSessionTransport(request: { method, params, _ in
            switch method {
            case "session/new": serial += 1; return .object(["sessionId": .string("handoff-\(serial)")])
            case "_plaude/companion":
                setupMedia.append(params["medium"]!.string)
                if failSetup { throw RPCError("Method not found", data: .object(["method": .string(method)])) }
                if pauseSetup { pauseSetup = false; return await withCheckedContinuation { setupGate = $0 } }
                return .object([:])
            case "session/prompt": prompts += 1; return .object(["stopReason": .string("end_turn")])
            case "session/load": return .object([:])
            default: throw RPCError("Unexpected wire method: " + method)
            }
        }, notify: { _, _ in }, bridge: { operation, _, _ in
            if operation == "begin", pauseBegin { pauseBegin = false; return await withCheckedContinuation { beginGate = $0 } }
            return operation == "call_tasks" ? .array([]) : .object([:])
        })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        store.isConnected = true; store.draft = "主窗口的草稿"; store.companionConfiguration = .object(["screenContext": .bool(false)])
        var microphones: [HandoffMicrophone] = []
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: {
            let mic = HandoffMicrophone(); microphones.append(mic); return mic
        })
        let call = ClawdCallController(store: store, preferences: prefs, voice: voice)
        var outsideClicks: [(NSEvent) -> Void] = []
        let surface = ClawdCallWindow(controller: call, frameAutosaveName: suite, observeGlobalClicks: { handler in outsideClicks.append(handler); return nil })
        defer { surface.close(); call.stop() }
        call.onActivity = { [weak surface] in surface?.synchronizePresentation() }
        @MainActor func pause(_ milliseconds: Int = 40) async throws { try await Task.sleep(for: .milliseconds(milliseconds)) }
        @MainActor func wait(_ name: String, _ ready: () -> Bool) async throws {
            for _ in 0..<500 { if ready() { return }; try await pause(10) }
            throw RPCError("Timeout: " + name)
        }
        @MainActor func sameFrame(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) + abs(a.minY - b.minY) + abs(a.width - b.width) + abs(a.height - b.height) < 3
        }
        let bounds = NSScreen.main!.visibleFrame
        let owner = NSPanel(contentRect: CGRect(x: bounds.midX - 60, y: bounds.minY + 150, width: 120, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        owner.orderFrontRegardless(); defer { owner.orderOut(nil) }
        let anchor = CGRect(x: owner.frame.midX - 20, y: owner.frame.minY + 20, width: 40, height: 31)
        surface.anchorCompanion(to: anchor, owner: owner, bodyWidth: 40)
        call.startText(); surface.companion.show(pin: true)
        try await wait("text connected") { call.phase == .connected }
        call.typed = "外部点击保留草稿"
        let outsideSession = call.session, outsideLife = call.lifetime
        guard let oldOutside = outsideClicks.last else { throw RPCError("Companion did not install its outside-click monitor") }
        func outsideEvent() -> NSEvent {
            NSEvent.mouseEvent(with: .leftMouseDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.001, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
        }
        oldOutside(outsideEvent())
        precondition(!surface.companion.visible && surface.window?.ignoresMouseEvents == true, "Pinned input did not collapse or release mouse events")
        precondition(call.active && call.session == outsideSession && call.lifetime == outsideLife && call.typed == "外部点击保留草稿", "Outside dismissal changed the actual conversation or draft")
        try await pause(30); surface.companion.show(pin: true)
        oldOutside(outsideEvent())
        precondition(surface.companion.visible, "An old outside-click callback closed a reopened input")
        try await pause(180)
        precondition(surface.window?.isVisible == true && surface.window?.ignoresMouseEvents == false)

        // Switch while the real production admission is awaiting its begin ACK.
        pauseBegin = true; call.typed = "同一段对话"; surface.companion.submitted();call.submitCompanionInput()
        try await wait("begin gate") { beginGate != nil }
        let lifetime = call.lifetime, bubbleBeforeVoice = surface.window!.frame
        call.enableVoice(); surface.show()
        if !InterfaceMotion.reduced(mode: prefs.motion, system: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
            precondition(sameFrame(surface.window!.frame, bubbleBeforeVoice), "Phone minimum size jumped ahead of the native spring")
        }
        beginGate?.resume(returning: .object([:])); beginGate = nil
        try await wait("voice prompt") { prompts == 1 && !call.busy }
        precondition(setupMedia.last == "voice", "Captured text medium overrode the current call")
        let session = call.session
        call.typed = "保留这份草稿"
        try await pause(800)
        let window = surface.window!
        window.setFrame(CGRect(x: bounds.minX + 90, y: bounds.minY + 100, width: 392, height: 456), display: true)
        let savedPhone = window.frame
        call.useText(); surface.synchronizePresentation(); try await pause(650)
        precondition(surface.presentation.mode == .companion && window.parent === owner && window.frame.width <= 236)
        try await wait("text editor focus") { window.firstResponder is ComposerTextView }
        call.enableVoice(); surface.show(); try await pause(650)
        precondition(!(window.firstResponder is ComposerTextView), "Hidden text editor stole voice focus")
        precondition(sameFrame(window.frame, savedPhone), "Bubble dimensions overwrote the phone position")

        // Reverse before the spring settles; no queued former mode may win.
        for _ in 0..<16 {
            call.useText(); surface.synchronizePresentation()
            call.enableVoice(); surface.show()
            try await pause(12)
        }
        try await pause(650)
        precondition(surface.presentation.mode == .conversation && window.parent == nil && sameFrame(window.frame, savedPhone))
        precondition(!(window.firstResponder is ComposerTextView), "A delayed text focus survived the reversals")
        precondition(call.session == session && call.lifetime == lifetime && call.typed == "保留这份草稿" && store.draft == "主窗口的草稿")

        // An interrupted bubble fade cannot later hide or dim the phone.
        call.useText(); surface.synchronizePresentation(); try await pause(70)
        surface.companion.collapse(); try await pause(30)
        let fadingAlpha = window.alphaValue
        call.enableVoice(); surface.show()
        precondition(abs(window.alphaValue - fadingAlpha) < 0.02, "Reversing a fade flashed to full opacity")
        try await pause(260)
        precondition(window.isVisible && window.alphaValue == 1 && surface.presentation.mode == .conversation)

        // A native drag during the transition takes ownership from the spring.
        call.useText(); surface.synchronizePresentation(); try await pause(25)
        call.enableVoice(); surface.show(); try await pause(25)
        window.setFrame(CGRect(x: bounds.minX + 160, y: bounds.minY + 130, width: 410, height: 470), display: true)
        let dragged = window.frame
        try await pause(500)
        precondition(sameFrame(window.frame, dragged), "The old spring pulled back the user's window")

        // A previous recognizer's queued failure must not end the new capture.
        microphones.last?.onError?("旧识别错误")
        call.useText(); call.enableVoice(); surface.show(); try await pause(180)
        precondition(call.voiceCall && call.error == nil)

        // The ordinary compact phone must release its surface when the same
        // conversation returns to text, even with no sharing transition.
        let compactSession=call.session,compactLifetime=call.lifetime
        surface.presentation.showIsland();try await pause(400)
        precondition(surface.presentation.mode == .island)
        call.useText();surface.synchronizePresentation();try await pause(650)
        precondition(surface.presentation.mode == .companion && window.parent === owner && !voice.active)
        precondition(call.session == compactSession && call.lifetime == compactLifetime)
        call.enableVoice();surface.show();try await pause(650)
        precondition(sameFrame(window.frame,dragged))

        // An island's delayed projection cannot keep text attached to the top.
        surface.presentation.sharingChanged(true); try await pause(40)
        call.useText(); surface.synchronizePresentation(); try await pause(650)
        precondition(surface.presentation.mode == .companion && window.parent === owner && !voice.active)
        call.enableVoice(); surface.show(); try await pause(650)
        precondition(sameFrame(window.frame, dragged))

        // A second handoff during the setup ACK changes reasoning once more,
        // then submits exactly one prompt under the final medium.
        call.useText(); surface.synchronizePresentation(); call.typed = "继续这段对话"
        pauseSetup = true; let before = prompts
        call.submitCompanionInput(); try await wait("setup gate") { setupGate != nil }
        precondition(setupMedia.last == "text")
        call.enableVoice(); surface.show(); setupGate?.resume(returning: .object([:])); setupGate = nil
        try await wait("final medium prompt") { prompts == before + 1 && !call.busy }
        precondition(setupMedia.suffix(2) == ["text", "voice"])

        failSetup = true; call.typed = "连接失败可重试"; call.sendTyped()
        try await wait("typed setup failure") { call.replyFailure?.code == "companion_setup" }
        precondition(call.active && call.session == session && call.lifetime == lifetime)
        precondition(!call.replyFailure!.message.contains("plaude/"))
        failSetup = false; call.retryReply()
        try await wait("setup retry") { call.replyFailure == nil && !call.busy }
        call.useText(); surface.synchronizePresentation(); call.typed = ""
        call.newTextConversation()
        try await wait("new text conversation") { call.phase == .connected }
        try await pause(250)
        precondition(window.isVisible && surface.companion.visible && window.alphaValue == 1, "Previous conversation fade hid the new chat")
        call.end(); try await pause(250)

        // Cancelling pending microphone authorization into text must connect,
        // and a subsequently granted old authorization must not start capture.
        var permission: CheckedContinuation<Bool, Never>?
        var starts = 0
        let pendingVoice = VoiceInput(requestMicrophone: { await withCheckedContinuation { permission = $0 } }, makeSession: { starts += 1; return HandoffMicrophone() })
        let pendingCall = ClawdCallController(store: store, preferences: prefs, voice: pendingVoice)
        defer { pendingCall.stop() }
        pendingCall.start(); try await wait("microphone authorization") { permission != nil }
        try await pause(600); pendingCall.useText()
        try await wait("dialing to text") { pendingCall.phase == .connected }
        permission?.resume(returning: true); permission = nil; try await pause(60)
        precondition(starts == 0 && !pendingVoice.active && pendingCall.medium == .text)
        try JSONSerialization.data(withJSONObject: ["passed": true, "rapidReversals": 16, "sessionAndDraftRetained": true, "savedPhoneFrame": true, "nativeFocusOwnership": true,
            "interruptedFade": true, "nativeMoveInterruptsSpring": true, "staleRecognitionRejected": true, "latestMediumBeforePrompt": true,
            "setupFailureRetry": true, "newChatSurvivesOldFade": true, "dialingToText": true, "hardwareMicrophone": false, "modelCalled": false], options: [.prettyPrinted])
            .write(to: folder.appendingPathComponent("native-handoff.json"))
        print("PASS: same-session handoff, 16 reversals, position/focus ownership, fade cancellation, pending authorization and setup retry")
    }
}

import AppKit
import PiKit
import ScreenCaptureKit
import WebKit
@testable import Plaude

@MainActor private final class StageMicrophone: DictationSession {
    var onPartial: ((String) -> Void)?
    var onError: ((String) -> Void)?
    var onStatus: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var starts = 0
    var stops = 0

    func start() { starts += 1; onStatus?("正在听写…") }
    func finish() async -> String { "" }
    func cancel() { stops += 1 }
}

@main @MainActor struct CallLive2DStage {
    private struct RenderState: Decodable {
        let role: String
        let outfit: String
        let expression: String?
        let mouth: Double
        let animated: Bool
        let draws: Int
        let width: Double
        let height: Double
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task {
            do {
                let output = try outputDirectory()
                try await verifyRenderer(output: output)
                try await verifyCall(speech: CommandLine.arguments.contains("--speech"), output: output)
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    private static func verifyRenderer(output: URL?) async throws {
        let coordinator = ClawdCallStageWeb.Coordinator()
        let web = coordinator.makeView()
        let window = show(web)
        defer { coordinator.dispose(); window.close() }
        let outfits: [(ClawdCallOutfit, String)] = [(.casual, "shihuku"), (.uniform, "seihuku")]
        var screenshots = Set<Data>()
        for role in CompanionCallCharacter.allCases {
            for (outfit, model) in outfits {
                let name = "\(role.rawValue)-\(model)"
                var presented = false
                coordinator.update(.init(role: role, outfit: outfit, speaking: false, level: 0,
                                         expression: .neutral, reduced: true)) {
                    presented = $0 == .presented
                }
                try await wait(name + " presents and draws") {
                    guard presented, let state = await state(web) else { return false }
                    return state.role == role.rawValue && state.outfit == model &&
                        state.width > 0 && state.height > 0 && state.draws > 0
                }
                let png = try await capture(web)
                try require(screenshots.insert(png).inserted, name + " repeated an earlier rendered portrait")
                if let output { try png.write(to: output.appendingPathComponent(name + ".png")) }
            }
        }
        try await wait("reduced-motion expression settles") { await state(web)?.expression == "neutral" }
        let reduced = try await requireState(web)
        try await Task.sleep(for: .milliseconds(250))
        let still = try await requireState(web)
        try require(!still.animated && still.draws == reduced.draws,
                    "Reduced motion did not settle to a single pose")
        print("PASS: WebKit drew six distinct character/outfit combinations; reduced motion stopped the render loop")

        coordinator.update(.init(role: .yui, outfit: .uniform, speaking: false, level: 0,
                                 expression: .neutral, reduced: false)) { _ in }
        try await wait("ambient motion resumes") {
            guard let state = await state(web) else { return false }
            return state.animated && state.draws > still.draws + 3
        }
        let closed = try await requireState(web).mouth
        coordinator.update(.init(role: .yui, outfit: .uniform, speaking: true, level: 0.85,
                                 expression: .amused, reduced: false)) { _ in }
        try await wait("voice envelope opens the Cubism mouth") {
            guard let state = await state(web) else { return false }
            return state.mouth > closed + 0.15
        }
        try await wait("the call's expression reaches the current model") { await state(web)?.expression == "amused" }
        coordinator.update(.init(role: .yui, outfit: .uniform, speaking: false, level: 0.85,
                                 expression: .neutral, reduced: false)) { _ in }
        try await wait("playback stop closes the Cubism mouth") {
            guard let state = await state(web) else { return false }
            return abs(state.mouth - closed) < 0.08
        }
        print("PASS: actual Cubism mouth parameter tracks playback and closes when playback ends")

        var obsolete = 0
        var final: ClawdCallStageResult?
        coordinator.update(.init(role: .iroha, outfit: .uniform, speaking: false, level: 0,
                                 expression: .neutral, reduced: true)) { _ in obsolete += 1 }
        coordinator.update(.init(role: .yukino, outfit: .casual, speaking: false, level: 0,
                                 expression: .neutral, reduced: true)) { _ in obsolete += 1 }
        coordinator.update(.init(role: .iroha, outfit: .casual, speaking: false, level: 0,
                                 expression: .neutral, reduced: true)) { final = $0 }
        try await wait("latest role and outfit survive overlapping loads") {
            guard final == .presented, let state = await state(web) else { return false }
            return state.role == "iroha" && state.outfit == "shihuku"
        }
        try await Task.sleep(for: .milliseconds(250))
        let winner = try await requireState(web)
        try require(obsolete == 0 && winner.role == "iroha" && winner.outfit == "shihuku",
                    "A superseded selection returned a result or replaced the latest model")

        let missingModel = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: missingModel, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: missingModel) }
        let production = ClawdCallStageAssets.current
        try FileManager.default.copyItem(at: production.assetRoot.appendingPathComponent("vendor"),
                                         to: missingModel.appendingPathComponent("vendor"))
        let missing = ClawdCallStageWeb.Coordinator(assets: .init(pageRoot: production.pageRoot, assetRoot: missingModel))
        let missingView = missing.makeView()
        let missingWindow = show(missingView)
        defer { missing.dispose(); missingWindow.close() }
        var result: ClawdCallStageResult?
        missing.update(.init(role: .yukino, outfit: .casual, speaking: false, level: 0,
                             expression: .neutral, reduced: false)) { result = $0 }
        try await wait("failed asset load reaches the native fallback") { result == .failed }
        print("PASS: rapid switches kept the latest selection; a missing model returned failure to the native host")
    }

    private static func verifyCall(speech: Bool, output: URL?) async throws {
        let suite = "live2d-call-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: index)
            NSWindow.removeFrame(usingName: suite)
        }
        var creations = 0
        var admissions = 0
        var lastAdmission: [String: JSON] = [:]
        var taskReads = 0
        var holdNext = false
        var pending: CheckedContinuation<JSON, Never>?
        func finishTurn() {
            let turn = pending
            pending = nil
            turn?.resume(returning: .object(["stopReason": .string("end_turn")]))
        }
        let transport = ClawdSessionTransport(request: { method, _, _ in
            switch method {
            case "session/new":
                creations += 1
                return .object(["sessionId": .string(suite)])
            case "_plaude/companion":
                return .object([:])
            case "session/prompt":
                guard holdNext else { return .object(["stopReason": .string("end_turn")]) }
                holdNext = false
                return await withCheckedContinuation { pending = $0 }
            default:
                throw RPCError("Unexpected stage fixture request: " + method)
            }
        }, notify: { _, _ in finishTurn() }, bridge: { method, _, fields in
            if method == "begin" { admissions += 1; lastAdmission = fields }
            if method == "call_tasks" { taskReads += 1; return .array([]) }
            return .null
        })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        store.isConnected = true
        store.sessionID = "work"
        store.draft = "原工作草稿"
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.clawdSounds = speech
        preferences.clawdCallTopics = false
        let microphone = StageMicrophone()
        let audio = ClawdAudio(preferences: preferences, dryRun: true)
        let voice = VoiceInput(requestMicrophone: { true }, makeSession: { microphone })
        let call = ClawdCallController(store: store, preferences: preferences, voice: voice, soundOutput: audio)
        let panel = ClawdCallWindow(controller: call, frameAutosaveName: suite, observeGlobalClicks: { _ in nil })
        defer { finishTurn(); panel.close(); call.end(); store.shutdown() }
        call.start()
        panel.show()
        try await wait("original call connects") { call.canSwitchVoice && call.session == suite && voice.active }
        guard let window = panel.window else { throw RPCError("The production call window did not open") }
        let lifetime = call.lifetime
        let starts = microphone.starts
        let stops = microphone.stops
        try await wait("Little C's regular call controls are visible") { findControl("clawd.call.character-picker", in: window) != nil }
        try require(findControl("clawd.call.live-stage", in: window) == nil, "Little C exposed the iPhone mode button")
        call.selectCharacter(.iroha)
        try await wait("Iroha is the native call role") { call.character == .iroha && !call.busy }
        try await press("clawd.call.live-stage", in: window)
        try await wait("actual call loads Iroha") { await state(stageWeb(in: window))?.role == "iroha" }
        guard let activeOutfit = await state(stageWeb(in: window))?.outfit else {
            throw RPCError("The initial outfit is unavailable")
        }
        let target: (button: String, model: String) = activeOutfit == "shihuku" ? ("uniform", "seihuku") : ("casual", "shihuku")
        let turns = admissions
        try await press("clawd.call.outfit." + target.button, in: window)
        try await wait("wardrobe selection presents inside the call") { await state(stageWeb(in: window))?.outfit == target.model }
        try require(creations == 1 && admissions == turns && call.lifetime == lifetime && call.session == suite &&
                    microphone.starts == starts && microphone.stops == stops && voice.active,
                    "The wardrobe operation restarted the microphone, added a turn, or changed the active session")

        holdNext = true
        call.typed = "换件衣服吧"
        call.sendTyped()
        try await wait("the natural-language outfit request is admitted") { pending != nil }
        guard let token = lastAdmission["companionTurnToken"],
              let ordinal = lastAdmission["ordinal"],
              let revision = lastAdmission["companionInputRevision"] else {
            throw RPCError("Wardrobe turn lacks the native command identity")
        }
        try require(lastAdmission["callWardrobe"] == .bool(true), "Wardrobe was not offered to this native call turn")
        var outfitReceipt: [String: JSON] = [
            "sessionID": .string(suite), "character": .string("iroha"), "outfit": .string("other"),
            "ordinal": ordinal, "turnToken": token, "inputRevision": revision, "lifetime": .string(UUID().uuidString)
        ]
        let outdated = call.applyVoiceOutfit(.object(outfitReceipt))
        try require(outdated.status == "stale", "An outfit receipt from a different call was accepted")
        outfitReceipt["lifetime"] = .string(lifetime)
        let applied = call.applyVoiceOutfit(.object(outfitReceipt))
        try require(applied.status == "selected" && applied.outfit?.rawValue == activeOutfit,
                    "The current call did not select the other outfit")
        try await wait("the confirmed natural-language outfit reaches the existing portrait") {
            await state(stageWeb(in: window))?.outfit == activeOutfit
        }
        try require(call.lifetime == lifetime && call.session == suite && creations == 1 && admissions == turns + 1,
                    "The native outfit receipt restarted or added a call turn")
        print("PASS: a confirmed wardrobe action changed the outfit within its owning language turn; a stale lifetime was refused")

        if speech {
            store.client.onUpdate?(suite, .object([
                "sessionUpdate": .string("agent_message_chunk"),
                "content": .object(["type": .string("text"),
                                   "text": .string("<ja>[EMO amused]はい、聞いてますよ、先輩。</ja><zh>嗯，我在听。</zh>")])
            ]))
            try await wait("Plaude PCM and the Chinese-captioned portrait animate together", seconds: 32) {
                if call.characterSpeechUnavailable { throw RPCError("Local character speech is unavailable") }
                guard call.speaking, call.outputLevel > 0, let render = await state(stageWeb(in: window)) else { return false }
                return render.mouth > 0.10 && call.subtitle == "嗯，我在听。"
            }
            print("PASS: local synthesized Japanese PCM drove the portrait while the actual call displayed Chinese subtitles")
        }
        finishTurn()

        try await press("clawd.call.Microphone", in: window)
        try await wait("microphone mutes in the stage") { call.microphoneMuted && !voice.active }
        try await press("clawd.call.MicrophoneSlash", in: window)
        try await wait("microphone unmutes in the stage") { !call.microphoneMuted && voice.active }
        if !call.characterSpeechUnavailable {
            try await press("clawd.call.Speaker", in: window)
            try await wait("speaker mutes in the stage") { call.speakerMuted && !call.speaking }
            try await press("clawd.call.SpeakerSlash", in: window)
            try await wait("speaker unmutes in the stage") { !call.speakerMuted }
        } else {
            print("SKIP: local character synthesis is unavailable, so the speaker control offers retry")
        }
        try await press("clawd.call.Keyboard", in: window)
        try await wait("call keyboard still exposes its text field") {
            accessibilityTree(window).contains {
                $0.accessibilityAttributeValue(.role) as? String == NSAccessibility.Role.textField.rawValue
            }
        }
        try await press("clawd.call.Keyboard", in: window)
        let previousTaskReads = taskReads
        guard let portrait = stageWeb(in: window) else { throw RPCError("The full call lost its portrait") }
        let portraitHeight = portrait.bounds.height
        try await press("clawd.call.tasks", in: window)
        try await wait("task shelf can request tasks beside a compact portrait") {
            taskReads > previousTaskReads && stageWeb(in: window) === portrait &&
                portrait.bounds.height < portraitHeight
        }
        try await press("clawd.call.tasks", in: window)
        try await wait("the full portrait returns after the task shelf") {
            guard stageWeb(in: window) === portrait, portrait.bounds.height >= portraitHeight - 1 else { return false }
            return await state(portrait)?.outfit == activeOutfit
        }
        try await press("clawd.call.music", in: window)
        try await wait("music remains in the call and keeps the hangup control available") {
            findControl("clawd.music.title", in: window) != nil &&
                findControl("clawd.call.hangup", in: window) != nil && call.lifetime == lifetime && voice.active
        }
        try await press("clawd.call.music", in: window)
        try await press("clawd.call.screen-share", in: window)
        try await wait("screen share management opens inside the same call") {
            findControl("clawd.share.panel", in: window) != nil &&
                findControl("clawd.share.choose", in: window) != nil &&
                findControl("clawd.call.hangup", in: window) != nil && call.lifetime == lifetime && voice.active
        }
        try await press("clawd.call.screen-share", in: window)
        try await wait("the same outfit returns from shared-screen controls") {
            await state(stageWeb(in: window))?.outfit == activeOutfit
        }
        try require(findControl("clawd.call.screen-share", in: window) != nil &&
                    findControl("clawd.call.to-companion", in: window) != nil &&
                    call.lifetime == lifetime && call.session == suite && panel.window === window &&
                    store.sessionID == "work" && store.draft == "原工作草稿",
                    "Stage controls replaced the native call window, session or main draft")
        await capturePanel(window, output: output, name: "iphone-call")
        try await verifyCamera(panel, window: window, outfit: activeOutfit, output: output)
        if #available(macOS 14.4, *) {
            try await verifyCameraDuringShare(panel, window: window, outfit: activeOutfit, output: output)
        }
        try await press("clawd.call.island", in: window)
        try await wait("compact call keeps the session and releases the large renderer") {
            panel.presentation.mode == .island && stageWeb(in: window) == nil &&
                call.lifetime == lifetime && voice.active
        }
        panel.show()
        try await wait("full call restores the selected costume") { await state(stageWeb(in: window))?.outfit == activeOutfit }
        try await press("clawd.call.to-companion", in: window)
        try await wait("switching to text releases the microphone and renderer") {
            call.medium == .text && !voice.active && stageWeb(in: window) == nil && call.lifetime == lifetime
        }
        call.enableVoice()
        panel.show()
        try await wait("voice resumes in the same call") {
            guard voice.active, call.lifetime == lifetime, call.session == suite else { return false }
            return await state(stageWeb(in: window))?.outfit == activeOutfit
        }
        try await press("clawd.call.hangup", in: window)
        try await wait("stage hangup releases the microphone") { call.phase == .ended && !voice.active }
        print("PASS: iPhone mode is available for the three-role call surface and preserves native call identity, microphone, keyboard, tasks, music, screen share controls, compact call, text handoff, work draft and hangup")
    }

    private static func verifyCamera(_ panel: ClawdCallWindow, window: NSWindow, outfit: String, output: URL?) async throws {
        let call = panel.controller
        let lifetime = call.lifetime
        let session = call.session
        try await press("clawd.call.camera", in: window)
        try await wait("camera opens as a compact square in the existing window") {
            guard panel.presentation.mode == .camera, panel.window === window,
                  abs(window.frame.width - window.frame.height) <= 1,
                  window.frame.width < 280, call.lifetime == lifetime,
                  call.session == session, call.voice.active,
                  findControl("clawd.call.screen-share", in: window) != nil,
                  findControl("clawd.call.camera-mic", in: window) != nil,
                  findControl("clawd.call.camera-speaker", in: window) != nil else { return false }
            return await state(stageWeb(in: window))?.outfit == outfit
        }
        await capturePanel(window, output: output, name: call.screenShare.sharing ? "camera-sharing" : "camera")
        try await press("clawd.call.camera-return", in: window)
        try await wait("camera returns to the same full call") {
            guard panel.presentation.mode == .conversation, panel.window === window,
                  window.frame.height >= 360, call.lifetime == lifetime,
                  call.session == session, call.voice.active else { return false }
            return await state(stageWeb(in: window))?.outfit == outfit
        }
        print("PASS: compact square camera and full iPhone call retained the same portrait, AppKit window, microphone and lifetime")
    }

    @available(macOS 14.4, *)
    private static func verifyCameraDuringShare(_ panel: ClawdCallWindow, window: NSWindow, outfit: String, output: URL?) async throws {
        let share = panel.controller.screenShare
        let sample = NSTextField(labelWithString: "Plaude Live2D fixture 417")
        sample.alignment = .center
        sample.font = .systemFont(ofSize: 28, weight: .semibold)
        let fixture = NSWindow(contentRect: .init(x: 80, y: 200, width: 440, height: 240),
                               styleMask: [.titled], backing: .buffered, defer: false)
        fixture.title = "Plaude Live2D ScreenCaptureKit fixture"
        fixture.backgroundColor = .systemPink
        fixture.isReleasedWhenClosed = false
        fixture.contentView = sample
        fixture.orderFrontRegardless()
        defer {
            share.stop()
            share.presentPicker = nil
            fixture.close()
        }
        var selected: SCWindow?
        try await wait("find the process's synthetic capture fixture") {
            let content = try await SCShareableContent.currentProcess
            selected = content.windows.first { $0.windowID == fixture.windowNumber }
            return selected != nil
        }
        guard let selected else { throw RPCError("The synthetic capture fixture is not available") }
        let filter = SCContentFilter(desktopIndependentWindow: selected)
        share.presentPicker = { [weak share] stream in share?.selected(filter, for: stream) }
        try await press("clawd.call.screen-share", in: window)
        try await press("clawd.share.choose", in: window)
        try await wait("a real stream captures the selected synthetic window") {
            if let error = share.error { throw RPCError(error) }
            return share.source?.windowID == fixture.windowNumber && share.observation != nil
        }
        let generation = share.generation
        let stream = share.stream
        try require(panel.presentation.mode == .conversation, "Starting capture displaced iPhone mode")
        try await verifyCamera(panel, window: window, outfit: outfit, output: output)
        try require(share.sharing && share.stream === stream && share.generation == generation &&
                    share.source?.windowID == fixture.windowNumber && share.observation != nil,
                    "Camera mode replaced or stopped the actual capture stream")
        print("PASS: camera mode preserved the exact ScreenCaptureKit stream and source generation for a synthetic window")
    }

    private static func capturePanel(_ window: NSWindow, output: URL?, name: String) async {
        guard let output, #available(macOS 14.4, *) else { return }
        do {
            try await Task.sleep(for: .milliseconds(300))
            let content = try await SCShareableContent.currentProcess
            guard let selected = content.windows.first(where: { $0.windowID == window.windowNumber }) else {
                throw RPCError("The fixture window is unavailable to ScreenCaptureKit")
            }
            let config = SCStreamConfiguration()
            config.width = max(1, Int(selected.frame.width * window.backingScaleFactor))
            config.height = max(1, Int(selected.frame.height * window.backingScaleFactor))
            config.showsCursor = false
            config.capturesAudio = false
            config.includeChildWindows = false
            config.ignoreShadowsSingleWindow = true
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: selected), configuration: config
            )
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw RPCError("No fixture screenshot returned")
            }
            try png.write(to: output.appendingPathComponent(name + ".png"))
            print("Captured owned fixture window \(name) in \(output.path)")
        } catch {
            print("SKIP: the owned fixture window screenshot was unavailable (\(error))")
        }
    }

    private static func show(_ view: NSView) -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 600, height: 500),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        view.frame = CGRect(origin: .zero, size: window.contentLayoutRect.size)
        window.contentView = view
        window.orderFrontRegardless()
        return window
    }

    private static func stageWeb(in window: NSWindow) -> WKWebView? {
        func find(_ view: NSView) -> WKWebView? {
            if let web = view as? WKWebView, web.url?.scheme == "plaude-call-stage" { return web }
            return view.subviews.lazy.compactMap(find).first
        }
        return window.contentView.flatMap(find)
    }

    private static func state(_ web: WKWebView?) async -> RenderState? {
        guard let web, let encoded = try? await web.evaluateJavaScript(
            "JSON.stringify(window.plaudeCallStage?.inspect())"
        ) as? String else { return nil }
        return try? JSONDecoder().decode(RenderState.self, from: Data(encoded.utf8))
    }

    private static func requireState(_ web: WKWebView) async throws -> RenderState {
        guard let state = await state(web) else { throw RPCError("Live2D renderer state is unavailable") }
        return state
    }

    private static func capture(_ web: WKWebView) async throws -> Data {
        let image = try await web.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else {
            throw RPCError("WebKit returned no portrait screenshot")
        }
        var painted = 0
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 8) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 8) {
                if let pixel = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   pixel.alphaComponent > 0.5, pixel.saturationComponent > 0.2 {
                    painted += 1
                }
            }
        }
        try require(painted > 30, "The canvas painted too few character pixels (\(painted))")
        return png
    }

    private static func outputDirectory() throws -> URL? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: "--output"), arguments.indices.contains(index + 1) else { return nil }
        let output = URL(fileURLWithPath: arguments[index + 1], isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        return output
    }

    private static func accessibilityTree(_ view: NSObject) -> [NSObject] {
        let children = (view.responds(to: NSSelectorFromString("accessibilityChildren")) ?
                        view.value(forKey: "accessibilityChildren") as? [NSObject] : nil) ??
            view.accessibilityAttributeValue(.children) as? [NSObject] ?? []
        return [view] + children.flatMap(accessibilityTree)
    }

    private static func findControl(_ identifier: String, in window: NSWindow) -> NSObject? {
        accessibilityTree(window).first {
            $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                $0.value(forKey: "accessibilityIdentifier") as? String == identifier
        }
    }

    private static func press(_ identifier: String, in window: NSWindow) async throws {
        try await wait(identifier + " exposes an accessibility action") {
            findControl(identifier, in: window) != nil
        }
        guard let button = findControl(identifier, in: window) else { throw RPCError("Missing " + identifier) }
        try require((button as AnyObject).accessibilityPerformPress?() == true, identifier + " did not accept a press")
    }

    private static func require(_ condition: @autoclosure () -> Bool, _ message: String) throws {
        if !condition() { throw RPCError(message) }
    }

    private static func wait(_ label: String, seconds: Double = 12,
                             _ condition: () async throws -> Bool) async throws {
        let deadline = ProcessInfo.processInfo.systemUptime + seconds
        while ProcessInfo.processInfo.systemUptime < deadline {
            if try await condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw RPCError("Timed out: " + label)
    }
}

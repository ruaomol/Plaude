import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Send through the real Pi process, with a disposable home and an offline provider.
@main struct ConversationSendMotionChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                let fm = FileManager.default
                guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
                      path.contains("/plaude-probe-"),
                      fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
                      !fm.fileExists(atPath: PiRuntime.home.path) else { throw RPCError("Expected a fresh isolated Pi home") }
                try PiRuntime.prepareDirectories()
                let agent = PiRuntime.home.appendingPathComponent("agent")
                let extensions = agent.appendingPathComponent("extensions")
                try fm.createDirectory(at: extensions, withIntermediateDirectories: true)
                try fm.copyItem(at: URL(fileURLWithPath:"Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"),
                                to: extensions.appendingPathComponent("offline.ts"))
                try #"{"defaultProvider":"fixture","defaultModel":"test"}"#.write(
                    to: agent.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
                try await run(fixture: agent)
                app.terminate(nil)
            } catch { fputs("FAIL: \(error)\n", stderr); exit(EXIT_FAILURE) }
        }
        app.run()
    }

    @MainActor private static func run(fixture: URL) async throws {
        let fm = FileManager.default
        let suite = "plaude.conversation-send-motion." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw RPCError("Missing isolated defaults") }
        let output = URL(fileURLWithPath: "Artifacts/conversation-send-motion-20261118", isDirectory: true)
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let captureIntermediateFrames = ProcessInfo.processInfo.environment["PLAUDE_CAPTURE_MOTION_FRAMES"] == "1"
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: fixture.appendingPathComponent("index.json"))
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.desktopClawdEnabled = false
        preferences.clawdSounds = false
        let window = NSWindow(contentRect: CGRect(x: 60, y: 60, width: 1080, height: 720),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.orderOut(nil); store.shutdown(); defaults.removePersistentDomain(forName: suite) }
        _ = try await store.client.start(executable: PiRuntime.executable, profile: suite)
        store.isConnected = true

        func mount() -> NSHostingView<AnyView> {
            let host = NSHostingView(rootView: AnyView(RootView().environmentObject(store).environmentObject(preferences).defaultAppStorage(defaults)))
            window.contentView = host
            window.makeKeyAndOrderFront(nil)
            return host
        }
        var host = mount()
        NSApp.activate(ignoringOtherApps: true)

        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        func require(_ success: Bool, _ why: String) throws { if !success { throw RPCError(why) } }
        func wait(_ why: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<300 {
                if try await condition() { return }
                try await Task.sleep(for: .milliseconds(16))
            }
            throw RPCError("Timed out: " + why)
        }
        func editor() -> ComposerTextView? {
            let views = descendants(host)
            let composerFrames = views.compactMap { $0 as? ConversationMotionAnchorView }.filter {
                $0.kind == .composer && $0.mode == store.mode && $0.usable
            }.map(\.windowRect)
            return views.compactMap { $0 as? ComposerTextView }.first { edit in
                guard edit.isEditable, !edit.isHiddenOrHasHiddenAncestor, !edit.visibleRect.isEmpty else { return false }
                let midpoint = edit.convert(CGPoint(x: edit.bounds.midX, y: edit.visibleRect.midY), to: nil)
                return composerFrames.contains { $0.contains(midpoint) }
            }
        }
        func transcriptWebView(excluding previous: WKWebView? = nil) async throws -> WKWebView {
            var found: WKWebView?
            try await wait("production transcript document") {
                for web in descendants(host).compactMap({ $0 as? WKWebView }) where web !== previous {
                    if (try? await web.evaluateJavaScript("typeof window.plaudeUpdate==='function'")) as? Bool == true {
                        found = web; return true
                    }
                }
                return false
            }
            guard let found else { throw RPCError("Transcript renderer missing") }
            return found
        }
        func isCurrent(_ web: WKWebView) -> Bool { descendants(host).contains { $0 === web } }
        func screenshot(_ name: String) throws {
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw RPCError("Unable to capture fixture window") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        func flight() -> ConversationWelcomeFlightView? {
            descendants(host).compactMap { $0 as? ConversationWelcomeFlightView }.first
        }
        func flightSample() -> [Double]? {
            guard let layer = flight()?.flyingMark else { return nil }
            let visible = layer.presentation() ?? layer
            guard !visible.isHidden, visible.opacity > 0.02, !visible.frame.isEmpty else { return nil }
            return [visible.frame.midX, visible.frame.midY, visible.frame.width, Double(visible.opacity)]
        }
        func inOverlay(_ slot: [String: Double], from web: WKWebView, to overlay: NSView) -> CGRect? {
            guard let x = slot["x"], let y = slot["y"], let w = slot["w"], let h = slot["h"],
                  let width = slot["viewportWidth"], let height = slot["viewportHeight"],
                  width > 0, height > 0 else { return nil }
            let sx = web.bounds.width / width, sy = web.bounds.height / height
            let origin = web.isFlipped ? web.bounds.minY + sy * y : web.bounds.maxY - sy * (y + h)
            let rect = CGRect(x: web.bounds.minX + x * sx, y: origin, width: w * sx, height: h * sy)
            return overlay.convert(rect, from: web)
        }
        func pressReturn(_ editor: ComposerTextView) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36) else { throw RPCError("Cannot create local Return") }
            editor.keyDown(with: event)
        }
        func setMarked(_ value: String, in editor: ComposerTextView) {
            editor.setMarkedText(value, selectedRange: NSRange(location: value.utf16.count, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        }
        var preparedWeb: WKWebView?
        func prepare(_ mode: WorkspaceMode, motion: String) async throws -> WKWebView {
            try await wait("previous conversation ready for navigation") {
                !store.isLoading && !store.isSubmitting && !store.isConnecting && !store.libraryWorking
            }
            store.newConversation(mode)
            store.workspace = PiRuntime.workspace.path
            preferences.motion = motion
            do {
                try await wait("editable home composer in \(mode)") { store.mode == mode && store.showsConversationHome && editor() != nil }
            } catch {
                try screenshot(mode.rawValue.lowercased() + "-navigation-failure")
                throw RPCError("Could not open \(mode) home, current=\(store.mode), page=\(store.page), home=\(store.showsConversationHome), rows=\(store.transcript.items.count), busy=\(store.busy), editors=\(descendants(host).filter { $0 is ComposerTextView }.count)")
            }
            let web = try await transcriptWebView(excluding: preparedWeb)
            preparedWeb = web
            return web
        }
        func installMonitor(in web: WKWebView) async throws {
            _ = try await web.evaluateJavaScript(#"""
                (()=>{ window.motionObserve?.stop();
                const update=window.plaudeUpdate;
                const log={frames:[],snapshots:[],stop(){cancelAnimationFrame(next);window.plaudeUpdate=update}};
                window.plaudeUpdate=snapshot=>{
                  log.snapshots.push({t:performance.now(),mode:snapshot.mode,sessionID:snapshot.sessionID,busy:snapshot.busy,
                    sendMotion:snapshot.sendMotion||null,rows:(snapshot.items||[]).map(({id,kind})=>({id,kind}))});
                  return update(snapshot);
                };
                let next;
                function step(){
                  const animated=[...document.querySelectorAll('[data-message-id][data-send-arrival]')].map(el=>{
                    const paint=el.querySelector('.user-bubble,.message-attachments');
                    return {id:el.dataset.messageId,transform:paint?getComputedStyle(paint).transform:'none'};
                  });
                  const slot=document.querySelector('[data-welcome-spark-slot]');
                  const r=slot?.getBoundingClientRect();
                  log.frames.push({t:performance.now(),animated,held:!!document.querySelector('[data-welcome-spark-held]'),target:r?{x:r.x,y:r.y,w:r.width,h:r.height,viewportWidth:innerWidth,viewportHeight:innerHeight}:null});
                  next=requestAnimationFrame(step);
                }
                next=requestAnimationFrame(step);window.motionObserve=log;return true;})()
                """#)
        }
        func liftMonitor(in web: WKWebView) async throws -> [String: Any] {
            (try await web.evaluateJavaScript("window.motionObserve.stop();({frames:window.motionObserve.frames,snapshots:window.motionObserve.snapshots})")) as? [String: Any] ?? [:]
        }

        var promptIndex = 0
        var evidence: [[String: Any]] = []
        func send(in web: WKWebView, mode: WorkspaceMode, home: Bool, reduced: Bool = false, fast: Bool = false) async throws {
            promptIndex += 1
            let index = promptIndex
            let title = "\(mode.rawValue.lowercased())-\(index)"
            try await wait("editable composer for \(title)") { !store.busy && editor() != nil }
            guard let input = editor() else { throw RPCError("Missing composer for \(title)") }
            let welcomeSource = descendants(host).compactMap { $0 as? ConversationMotionAnchorView }
                .first { $0.kind == .welcome && $0.mode == mode && $0.usable }?.windowRect
            if home { try require(welcomeSource != nil, "Welcome artwork has no visible source frame in \(mode)") }
            try require(window.makeFirstResponder(input), "Could not focus the composer for \(title)")
            store.draft = ""
            try await wait("empty editor") { input.string.isEmpty }
            setMarked("ni", in: input)
            try require(input.hasMarkedText() && store.draft.isEmpty, "Uncommitted Chinese input leaked into the draft")
            input.insertText("你", replacementRange: input.markedRange()); input.unmarkText()
            input.insertText(fast ? " fast fixture \(index)" : " fixture \(index)", replacementRange: input.selectedRange())
            let text = input.string
            try await wait("committed Chinese draft for \(title)") { store.draft == text && text.hasPrefix("你") }
            try await installMonitor(in: web)
            try pressReturn(input)
            var marks: [[Double]] = []
            var intermediateImage = false
            var item: TranscriptItem?
            for _ in 0..<38 {
                if let sample = flightSample() {
                    marks.append(sample)
                    if captureIntermediateFrames, home, !intermediateImage, let first = marks.first,
                       hypot(sample[0] - first[0], sample[1] - first[1]) > 8 {
                        try screenshot(title + "-flight")
                        intermediateImage = true
                    }
                }
                if store.transcript.items.last(where: { $0.kind == .user })?.text == text {
                    item = store.transcript.items.last(where: { $0.kind == .user })
                }
                try await Task.sleep(for: .milliseconds(15))
            }
            guard let item else { throw RPCError("Return did not submit the committed message \(title)") }
            try require(isCurrent(web), "Send rebuilt the warmed transcript WebView")
            let submittedPath = fixture.appendingPathComponent("prompt-\(index)")
            try await wait("local prompt request \(title)") { fm.fileExists(atPath: submittedPath.path) }
            try require(try String(contentsOf: submittedPath, encoding: .utf8).contains(text), "Pi received different text")
            if !fast {
                // While the real turn is still waiting, fresh marked text must
                // survive the incoming assistant reply and stay out of the payload.
                try await wait("editor available on stream") { editor() != nil }
                guard let nextEditor = editor() else { throw RPCError("Post-send editor unavailable") }
                _ = window.makeFirstResponder(nextEditor)
                setMarked("hao", in: nextEditor)
                try require(nextEditor.hasMarkedText() && store.draft.isEmpty, "Follow-up composition did not stay with the editor")
                try Data().write(to: fixture.appendingPathComponent("release-\(index)"))
                try await wait("first response token while composing") {
                    store.transcript.items.contains { $0.kind == .assistant && $0.text.contains("Fixture reply \(index)") }
                }
                try require(editor() === nextEditor && nextEditor.hasMarkedText(), "Streaming interrupted marked input")
                nextEditor.insertText("好", replacementRange: nextEditor.markedRange()); nextEditor.unmarkText()
                try await wait("preserved follow-up draft") { store.draft == "好" }
            }
            try await wait("settled transcript \(title)") {
                guard !store.busy else { return false }
                return (try? await web.evaluateJavaScript("document.body.innerText.includes('Fixture reply \(index)')")) as? Bool == true
            }
            let monitor = try await liftMonitor(in: web)
            let frames = monitor["frames"] as? [[String: Any]] ?? []
            let animations = frames.flatMap { $0["animated"] as? [[String: Any]] ?? [] }
            let animatedIDs = Set(animations.compactMap { $0["id"] as? String })
            let distinctTransforms = Set(animations.compactMap { $0["transform"] as? String }.filter { $0 != "none" })
            let animationTimes = frames.compactMap { frame -> Double? in
                guard let visible = frame["animated"] as? [[String: Any]], !visible.isEmpty else { return nil }
                return frame["t"] as? Double
            }
            let held = frames.contains { $0["held"] as? Bool == true }
            let slots = frames.compactMap { $0["target"] as? [String: Double] }
            let target = !slots.isEmpty
            let result: [String: Any] = ["mode": mode.rawValue, "home": home, "fast": fast, "reduced": reduced,
                "input": text, "row": item.id, "animatedRows": animatedIDs.sorted(), "frameCount": frames.count,
                "animationFrameCount": animationTimes.count,
                "longestAnimationFrameIntervalMS": zip(animationTimes.dropFirst(), animationTimes).map(-).max() ?? 0,
                "distinctTransforms": distinctTransforms.count, "held": held, "targetSlots": slots, "flight": marks]
            var diagnostics = result
            diagnostics["snapshots"] = monitor["snapshots"]
            try JSONSerialization.data(withJSONObject: diagnostics, options: [.prettyPrinted, .sortedKeys])
                .write(to: output.appendingPathComponent(title + "-diagnostics.json"))
            if reduced {
                try require(animatedIDs.isEmpty && marks.isEmpty && !held, "Reduced motion played a send or welcome animation")
            } else {
                try require(animatedIDs == [item.id] && distinctTransforms.count >= 2,
                    "Expected real intermediate frames only for the admitted row \(item.id), observed \(animatedIDs) / \(distinctTransforms)")
                if home && !fast {
                    let centers = Set(marks.map { "\(Int($0[0].rounded())):\(Int($0[1].rounded()))" })
                    try require(held && target && marks.count >= 3 && centers.count >= 3, "Expected one measured welcome spark flight: \(marks), held=\(held), target=\(target)")
                    guard let source = welcomeSource, let overlay = flight(), let first = marks.first, let last = marks.last,
                          let slot = slots.last, let destination = inOverlay(slot, from: web, to: overlay) else {
                        throw RPCError("Missing coordinate space for welcome handoff")
                    }
                    let local = overlay.convert(source, from: nil)
                    try require(hypot(first[0] - local.midX, first[1] - local.midY) < 40, "Spark did not start at the greeting")
                    try require(hypot(last[0] - destination.midX, last[1] - destination.midY) < 6 && abs(last[2] - destination.width) < 2,
                                "Spark did not join the original status artwork at its measured position and size")
                    try require(first[2] - last[2] > 1, "The traveling artwork did not resize")
                } else if !home {
                    try require(marks.isEmpty && !held, "Follow-up unexpectedly relaunched the welcome spark")
                }
            }
            try await wait("welcome overlay and held destination clear") {
                guard flightSample() == nil else { return false }
                return (try? await web.evaluateJavaScript("!document.querySelector('[data-welcome-spark-held]')")) as? Bool == true
            }
            if mode == .chat {
                try await wait("original completion mark settles below the reply") {
                    (try? await web.evaluateJavaScript(#"""
                        (()=>{const mark=document.querySelector('[data-turn-mark="settled"]'),
                          slot=[...document.querySelectorAll('.turn-mark-slot')].find(el=>el.getClientRects().length);
                          if(!mark||!slot)return false;
                          const a=mark.getBoundingClientRect(),b=slot.getBoundingClientRect();
                          return Math.abs(a.x-b.x)<1.5&&Math.abs(a.y-b.y)<1.5&&Math.abs(a.width-b.width)<1.5;})()
                        """#)) as? Bool == true
                }
            }
            try screenshot(title + "-settled")
            evidence.append(result)
        }

        for mode in [WorkspaceMode.chat, .code] {
            let web = try await prepare(mode, motion: "system")
            try screenshot(mode.rawValue.lowercased() + "-home")
            try await send(in: web, mode: mode, home: true)
            try await send(in: web, mode: mode, home: false)
        }
        let fast = try await prepare(.chat, motion: "system")
        try await send(in: fast, mode: .chat, home: true, fast: true)
        // Returning to a page with finished history must not replay its send.
        host = mount()
        let restored = try await transcriptWebView(excluding: fast)
        try await wait("restored completed history") {
            (try? await restored.evaluateJavaScript("document.body.innerText.includes('Fixture reply 5')")) as? Bool == true
        }
        try require((try await restored.evaluateJavaScript("!document.querySelector('[data-send-arrival],[data-welcome-spark-held]')")) as? Bool == true && flightSample() == nil,
                    "Restoring history replayed the entrance")
        preparedWeb = restored
        let reduced = try await prepare(.code, motion: "reduced")
        try await send(in: reduced, mode: .code, home: true, reduced: true)
        let report: [String: Any] = ["passed": true, "historyRemountDidNotReplay": true, "externalProviderRequests": 0, "scenarios": evidence]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("native-verification.json"))
        print("PASS: real Chat and Code Return, IME, Pi prompt/reply, shared spark frames, new rows only, fast responses, history restore, and reduced motion")
    }
}

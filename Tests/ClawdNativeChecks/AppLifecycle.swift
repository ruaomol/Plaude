import AppKit
import PiKit
import SwiftUI
import WebKit
import ImageIO
import ScreenCaptureKit
import CoreImage
@testable import Plaude

@MainActor
private final class LaunchStageFixture: ObservableObject {
    @Published var stage: AppStartupStage = .preparing
    var soundEvents: [ClaudeUICue] = []
}

private struct LaunchHost<Workspace: View>: View {
    @ObservedObject var fixture: LaunchStageFixture
    var reduced: Bool
    @ViewBuilder var workspace: () -> Workspace

    var body: some View {
        AppLaunchPresentation(stage: fixture.stage, playSound: { fixture.soundEvents.append($0) }, workspace: workspace)
            .environment(\.plaudeReduceMotion, reduced)
    }
}

/// Record only this process's fixture window. Layer.render(in:) omits some
/// compositor transforms and synchronously traverses every web view and tile.
@available(macOS 14.4, *)
private final class LaunchRecording: NSObject, SCStreamOutput {
    private let queue = DispatchQueue(label: "plaude.launch.preview")
    private let renderer = CIContext(options: [.cacheIntermediates: false])
    private var frames: [(Double, CGImage)] = []
    private var stream: SCStream?

    @MainActor func start(_ window: NSWindow) async throws {
        window.orderBack(nil)
        let content = try await SCShareableContent.currentProcess
        guard let own = content.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else {
            throw RPCError("Launch fixture window not available")
        }
        let filter = SCContentFilter(desktopIndependentWindow: own)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width)
        config.height = Int(filter.contentRect.height)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.captureResolution = .nominal
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let capture = SCStream(filter: filter, configuration: config, delegate: nil)
        try capture.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        stream = capture
        try await capture.startCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let status = attachments.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              let pixelBuffer = sample.imageBuffer else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        guard let copy = renderer.createCGImage(image, from: image.extent, format: .RGBA8,
                          colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!, deferred: false) else { return }
        frames.append((sample.presentationTimeStamp.seconds, copy))
    }

    @MainActor func stop(after start: Double) async throws -> [(Double, CGImage)] {
        try await stream?.stopCapture()
        stream = nil
        return queue.sync { frames.filter { $0.0 >= start } }
    }
}

/// Native startup scene and workspace handoff in an isolated window.
@main struct AppLifecycleChecks {
    @MainActor static func main() {
        let app = NSApplication.shared
        let showWindow = CommandLine.arguments.contains("--show-window")
        app.setActivationPolicy(showWindow || CommandLine.arguments.contains("--preview") ? .accessory : .prohibited)
        Task { @MainActor in
            do {
                let folder = URL(fileURLWithPath: showWindow ? "Artifacts/app-launch-scene-20261118" : ".build/app-lifecycle-offscreen")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let launch = try await checkLaunch(in: folder, showWindow: showWindow)
                if launch["preview"] != nil { app.terminate(nil); return }
                let report: [String: Any] = [
                    "passed": true,
                    "scope": "Production native launch and workspace views with an isolated stage fixture",
                    "launch": launch,
                ]
                try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                    .write(to: folder.appendingPathComponent("native.json"), options: .atomic)
                print("PASS: dedicated launch scene and phase handoff, workspace isolation, reduced motion and reconnect without replay")
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor private static func checkLaunch(in folder: URL, showWindow: Bool) async throws -> [String: Any] {
        let suite = "plaude.native-lifecycle." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { throw RPCError("Could not isolate defaults") }
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: temporary)
        }
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set(CommandLine.arguments.contains("--preview") ? "zh-CN" : "en", forKey: "interfaceLocale")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: temporary.appendingPathComponent("index.json"))
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.desktopClawdEnabled = false
        preferences.clawdSounds = false
        preferences.interfaceSounds = true
        preferences.interfaceVolume = 0.61
        preferences.applyInterfaceAudio()
        store.workspace = temporary.path

        let preview = CommandLine.arguments.contains("--preview")
        let code = CommandLine.arguments.contains("--code")
        let darkPreview = preview && CommandLine.arguments.contains("--dark")
        if preview {
            // Fixed entries from the Chinese HomeCopy pool make the animated
            // landing comparable across builds without changing user defaults.
            if code { store.mode = .code }
            if darkPreview { store.sidebarVisible = false }
            store.homeGreeting = "蟹邀，坐下聊聊。"
            store.homePrompt = "字由提问，想到就说。"
        }
        let window = makeWindow(frame: NSRect(x: 50, y: 90, width: preview ? 1024 : 800, height: preview ? 680 : 560))
        window.appearance = NSAppearance(named: darkPreview ? .darkAqua : .aqua)
        defer { window.orderOut(nil); store.shutdown() }

        func mount(_ fixture: LaunchStageFixture, reduced: Bool) -> NSView {
            preferences.motion = reduced ? "reduced" : "system"
            let host = NSHostingView(rootView: LaunchHost(fixture: fixture, reduced: reduced) {
                RootView()
            }.environmentObject(store).environmentObject(preferences))
            window.contentView = host
            if showWindow { window.makeKeyAndOrderFront(nil) }
            host.layoutSubtreeIfNeeded()
            return host
        }

        func requireIsolatedEditor(_ host: NSView, phase: String) throws {
            if let editor = findComposer(in: host) {
                try require(!editor.isEditable && window.firstResponder !== editor, "Workspace editor accepted input during \(phase)")
            }
            try require(!store.canSend, "A launch stage offered to send before Pi")
        }

        func artwork(in view: NSView) -> LaunchArtwork? {
            if let element = view as? LaunchArtwork { return element }
            return view.subviews.lazy.compactMap { artwork(in: $0) }.first
        }

        func welcome(in view: NSView) -> ConversationMotionAnchorView? {
            if let element = view as? ConversationMotionAnchorView, element.kind == .welcome { return element }
            return view.subviews.lazy.compactMap { welcome(in: $0) }.first
        }

        func checkLanding(_ host: NSView) throws -> CALayer {
            guard let scene = artwork(in: host), let mark = scene.layer?.sublayers?.first,
                  let landing = welcome(in: host) else { throw RPCError("Missing launch or welcome mark") }
            let target = scene.convert(landing.bounds, from: landing)
            try require(abs(mark.frame.midX - target.midX) <= 1 && abs(mark.frame.midY - target.midY) <= 1 &&
                        abs(mark.frame.width - target.width) <= 1 && abs(mark.frame.height - target.height) <= 1,
                        "Launch mark missed the real welcome bounds \(target), got \(mark.frame)")
            return mark
        }

        let fixture = LaunchStageFixture()
        if preview {
            guard #available(macOS 14.4, *) else { throw RPCError("Preview requires macOS 14.4 for own-window capture") }
            window.styleMask = [.borderless]
            window.backgroundColor = NSColor(Theme.canvas)
            let recording = LaunchRecording()
            try await recording.start(window)
            let host = mount(fixture, reduced: false)
            let suffix = (code ? "-code" : "") + (darkPreview ? "-dark" : "")
            let output = URL(fileURLWithPath: "Artifacts/Plaude-launch\(suffix).gif")
            try FileManager.default.createDirectory(at: output.deletingLastPathComponent(), withIntermediateDirectories: true)
            let start = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            for (delay, phase) in [(0.35, AppStartupStage.connecting), (0.98, .restoringHistory), (1.18, .ready)] {
                let elapsed = CMClockGetTime(CMClockGetHostTimeClock()).seconds - start
                if delay > elapsed { try await Task.sleep(for: .seconds(delay - elapsed)) }
                fixture.stage = phase
                host.layoutSubtreeIfNeeded()
            }
            let mark = try checkLanding(host)
            try require(mark.animation(forKey: "flight") != nil, "Missing motion to welcome")
            try await Task.sleep(for: .seconds(1.0))
            try require(artwork(in: host) == nil, "Launch scene did not release the welcome mark")
            let samples = try await recording.stop(after: start)
            try require(samples.count >= 12, "Too few composited frames to export a launch preview")
            guard let gif = CGImageDestinationCreateWithURL(output as CFURL, "com.compuserve.gif" as CFString, samples.count, nil) else {
                throw RPCError("Cannot export launch preview")
            }
            CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFLoopCount:0]] as CFDictionary)
            for (i, sample) in samples.enumerated() {
                let duration = i + 1 < samples.count ? samples[i+1].0 - sample.0 : 0.8
                CGImageDestinationAddImage(gif, sample.1, [kCGImagePropertyGIFDictionary:[kCGImagePropertyGIFDelayTime:duration]] as CFDictionary)
            }
            try require(CGImageDestinationFinalize(gif), "Could not finish preview")
            print("Captured \(samples.count) native frames at \(output.path)")
            return ["preview":output.path]
        }
        let host = mount(fixture, reduced: false)
        guard let scene = artwork(in: host), let mark = scene.layer?.sublayers?.first, let petals = mark.sublayers?.first else {
            throw RPCError("Missing launch artwork")
        }
        var opening = Set<Int>()
        let launchFrame = try capture(host)
        for _ in 0..<12 {
            try requireIsolatedEditor(host, phase: "preparation")
            try await Task.sleep(for: .milliseconds(22))
            if let line = mark.sublayers?.last?.presentation() as? CAShapeLayer {
                opening.insert(Int(line.strokeEnd * 1000))
            }
        }
        try await Task.sleep(for: .milliseconds(150))
        let started = try capture(host, to: folder.appendingPathComponent("launch-preparing.png"))
        let entranceFrames = opening.count
        try require(entranceFrames > 2, "Launch entrance did not render intermediate frames")
        try require(fixture.soundEvents == [.launch], "Opening stroke must produce exactly one cue")
        try launchFrame.write(to: folder.appendingPathComponent("launch-first.png"))

        fixture.stage = .connecting
        // Mount the real editor and WebKit first. During concurrent builds the
        // initial layout alone can consume the entire stage-label transition.
        host.layoutSubtreeIfNeeded()
        try requireIsolatedEditor(host, phase: "workspace mount")
        try await Task.sleep(for: .milliseconds(700))
        try requireIsolatedEditor(host, phase: "connection")
        let connecting = try capture(host, to: folder.appendingPathComponent("launch-connecting.png"))
        // cacheDisplay renders the model layer. Sample actual compositor poses
        // separately so changing stage text cannot make a frozen mark pass.
        try require(artwork(in: host) === scene, "Mounting the workspace replaced the opening animation")
        var breathing = Set<Int>()
        var waitingFrames = [connecting]
        for _ in 0..<8 {
            try await Task.sleep(for: .milliseconds(34))
            if let pose = petals.presentation() { breathing.insert(Int(pose.transform.m11 * 1000)) }
            waitingFrames.append(try capture(host))
        }
        let waitingCount = breathing.count
        try require(waitingCount > 2, "The flower did not breathe during a sustained startup phase")
        let waitingCopy = try Set(waitingFrames.map(launchStatusPixels))
        try require(waitingCopy.count == 1, "Waiting motion changed the stage text or its layout")

        fixture.stage = .restoringHistory
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(280))
        try requireIsolatedEditor(host, phase: "history")
        let history = try capture(host, to: folder.appendingPathComponent("launch-history.png"))
        let stageCopy = try Set([started, connecting, history].map(launchStatusPixels))
        try require(stageCopy.count == 3, "Distinct startup stage text did not render")

        try require(fixture.soundEvents == [.launch], "Pi progress cannot retrigger launch audio")
        let readySince = ProcessInfo.processInfo.systemUptime
        fixture.stage = .ready
        var revealFrames = [try capture(host)]
        let landingMark = try checkLanding(host)
        try require(landingMark === mark, "Handoff replaced the launch artwork")
        var flightFrames = Set<Int>()
        var editableAfter: TimeInterval?
        var handoffFrame: Data?
        for _ in 0..<12 {
            try await Task.sleep(for: .milliseconds(18))
            let elapsed = ProcessInfo.processInfo.systemUptime - readySince
            if editableAfter == nil, let editor = findComposer(in: host), editor.isEditable && !editor.visibleRect.isEmpty {
                editableAfter = elapsed
            }
            if let pose = mark.presentation() {
                flightFrames.insert(Int(pose.position.y * 100))
            }
            let frame = try capture(host)
            if handoffFrame == nil && elapsed >= 0.12 { handoffFrame = frame }
            revealFrames.append(frame)
        }
        try (handoffFrame ?? revealFrames[revealFrames.count / 2]).write(to: folder.appendingPathComponent("workspace-handoff.png"))
        let revealCount = Set(revealFrames).count
        try require(revealCount > 2, "Workspace handoff did not render intermediate frames")
        try require(flightFrames.count > 2, "The mark jumped to the destination")
        let exitDuration = 0.42
        guard let editableAfter, editableAfter < exitDuration else {
            throw RPCError("Input was unavailable during the handoff")
        }
        try await waitFor("real workspace editor") {
            findComposer(in: host).map { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty } ?? false
        }
        guard let editor = findComposer(in: host) else { throw RPCError("Missing native workspace editor") }
        try require(window.makeFirstResponder(editor), "The ready editor rejected first responder")
        editor.insertText("Draft after launch", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitFor("ready draft") { store.draft == "Draft after launch" }
        try await waitFor("launch layer removal") { artwork(in: host) == nil }
        try require(fixture.soundEvents == [.launch, .launchLanding], "Workspace handoff must have one settling cue")
        let audio = ClaudeUIAudio.shared.debugConfiguration
        try require(audio.enabled && abs(audio.volume - 0.61) < 0.001, "Clawd preferences overrode the main UI sound setting")
        try require(findComposer(in: host) === editor && window.firstResponder === editor, "Finishing the flight replaced the focused editor")
        let readyFrame = try capture(host, to: folder.appendingPathComponent("workspace-ready.png"))
        let lightCanvas = try sampleWorkspaceCanvas(readyFrame, appearance: .aqua)
        let lightLaunch = try sampleWorkspaceCanvas(started, appearance: .aqua)
        try require(lightLaunch == lightCanvas, "Light launch and workspace backgrounds differ")
        for frame in [connecting, history] {
            try require(try sampleWorkspaceCanvas(frame, appearance: .aqua) == lightCanvas, "Light launch changed background while loading")
        }

        store.isConnecting = true
        try await Task.sleep(for: .milliseconds(150))
        try require(findComposer(in: host) === editor && editor.isEditable && window.firstResponder === editor,
                    "Reconnect replayed the launch scene or replaced the editor")
        editor.insertText(" and during reconnect", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitFor("reconnect draft") { store.draft == "Draft after launch and during reconnect" }
        try require(fixture.soundEvents == [.launch, .launchLanding], "Reconnect replayed launch audio")
        store.isConnecting = false

        window.appearance = NSAppearance(named: .darkAqua)
        let darkFixture = LaunchStageFixture()
        let dark = mount(darkFixture, reduced: false)
        try await Task.sleep(for: .milliseconds(750))
        let darkFrame = try capture(dark, to: folder.appendingPathComponent("launch-dark.png"))
        try require(darkFrame != started, "Dark launch did not adapt the scene")

        // A reduced-motion scene appears static, then hands an early failure
        // directly to the normal workspace error surface.
        let failed = LaunchStageFixture()
        let reduced = mount(failed, reduced: true)
        try await Task.sleep(for: .milliseconds(100))
        try require(artwork(in: reduced)?.layer?.sublayers?.first?.sublayers?.allSatisfy {
            $0.animationKeys()?.isEmpty ?? true
        } == true, "Reduced motion retained compositor animations")
        let reducedFirst = try capture(reduced, to: folder.appendingPathComponent("launch-dark-reduced.png"))
        try await Task.sleep(for: .milliseconds(280))
        try require(try capture(reduced) == reducedFirst, "Reduced motion kept animating during launch")
        try require(reducedFirst != started, "Dark launch did not change the rendered scene")
        try requireIsolatedEditor(reduced, phase: "reduced-motion preparation")

        store.error = "Pi not available in this fixture"
        let beforeReady = ProcessInfo.processInfo.systemUptime
        failed.stage = .ready
        await Task.yield()
        try await waitFor("editable workspace after startup failure") {
            findComposer(in: reduced).map { $0.isEditable && !$0.isHiddenOrHasHiddenAncestor && !$0.visibleRect.isEmpty } ?? false
        }
        try require(failed.soundEvents.isEmpty, "Static launch must not play motion cues")
        let reducedHandoffMS = (ProcessInfo.processInfo.systemUptime - beforeReady) * 1000
        let errorFrame = try capture(reduced, to: folder.appendingPathComponent("workspace-startup-error.png"))
        let darkCanvas = try sampleWorkspaceCanvas(errorFrame, appearance: .darkAqua)
        let darkLaunch = try sampleWorkspaceCanvas(darkFrame, appearance: .darkAqua)
        try require(darkLaunch == darkCanvas, "Dark launch and workspace backgrounds differ")
        try require(try sampleWorkspaceCanvas(reducedFirst, appearance: .darkAqua) == darkCanvas, "Reduced launch background differs")
        guard let failedEditor = findComposer(in: reduced) else { throw RPCError("Missing released workspace editor") }
        try require(window.makeFirstResponder(failedEditor), "Early failure left the workspace editor blocked")
        failedEditor.setSelectedRange(NSRange(location: (store.draft as NSString).length, length: 0))
        failedEditor.insertText(" and after failure", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await waitFor("draft after startup failure") { store.draft == "Draft after launch and during reconnect and after failure" }

        store.transcript.user("Isolated workspace canvas sample")
        let darkDocument = try await transcriptColor(in: reduced, dark: true)
        _ = try capture(reduced, to: folder.appendingPathComponent("workspace-transcript-dark.png"))
        window.appearance = NSAppearance(named: .aqua)
        let lightDocument = try await transcriptColor(in: reduced, dark: false)
        _ = try capture(reduced, to: folder.appendingPathComponent("workspace-transcript-light.png"))

        // A rapid restore has no greeting target. Verify the actual transcript
        // and editor survive the in-place contraction, with no workspace reset.
        let historyFixture = LaunchStageFixture()
        historyFixture.stage = .restoringHistory
        let restored = mount(historyFixture, reduced: false)
        try await Task.sleep(for: .milliseconds(50))
        historyFixture.stage = .ready
        try await waitFor("fast restored conversation") { findComposer(in: restored)?.isEditable == true }
        let restoredEditor = findComposer(in: restored)
        try await Task.sleep(for: .milliseconds(700))
        try require(artwork(in: restored) == nil && findComposer(in: restored) === restoredEditor &&
                    store.transcript.items.last?.text == "Isolated workspace canvas sample" &&
                    store.draft == "Draft after launch and during reconnect and after failure",
                    "Fast handoff replaced the editor, transcript, or draft")
        _ = try capture(restored, to: folder.appendingPathComponent("rapid-restore.png"))

        func launchPixels(over fill: Color) throws -> Data {
            let covered = LaunchStageFixture()
            covered.stage = .connecting
            let scene = NSHostingView(rootView: LaunchHost(fixture: covered, reduced: true) {
                fill.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.environmentObject(store).environmentObject(preferences))
            window.contentView = scene
            return try capture(scene)
        }
        try require(try launchPixels(over: .red) == launchPixels(over: .blue), "The startup scene exposed the workspace underneath")

        let unavailable = AppStore(starting: true, defaults: defaults, sessionIndexURL: temporary.appendingPathComponent("unavailable-index.json"))
        defer { unavailable.shutdown() }
        unavailable.executable = temporary.appendingPathComponent("missing-pi").path
        try require(unavailable.startupStage == .preparing, "A cold AppStore skipped preparation")
        await unavailable.connect()
        try require(unavailable.startupStage == .ready && !unavailable.isConnected && unavailable.error != nil,
                    "An unavailable runtime stranded AppStore in the startup stage")

        return [
            "rapidRestoreKeepsEditor": true,
            "entranceFrames": entranceFrames,
            "waitingFrames": waitingCount,
            "handoffFrames": revealCount,
            "editorAvailableAfterReadyMilliseconds": editableAfter * 1000,
            "editorDeadlineMilliseconds": exitDuration * 1000,
            "flightFrames": flightFrames.count,
            "matchesWelcomeBounds": true,
            "workspaceIsolatedDuringStartup": true,
            "workspaceVisuallyCovered": true,
            "workspaceCompositedRGB": ["light": lightCanvas, "dark": darkCanvas],
            "launchCompositedRGB": ["light": lightLaunch, "dark": darkLaunch],
            "transcriptCSSCanvas": ["light": lightDocument, "dark": darkDocument],
            "displayedStages": ["preparing", "connecting", "restoringHistory"],
            "darkReducedStatic": true,
            "reducedHandoffWithEarlyFailureMilliseconds": reducedHandoffMS,
            "draftSurvivesReconnect": true,
            "draftSurvivesEarlyFailureHandoff": true,
            "missingRuntimeReleasesLaunch": true,
        ]
    }

    @MainActor private static func makeWindow(frame: NSRect) -> NSWindow {
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        return window
    }

    @MainActor private static func findComposer(in view: NSView) -> ComposerTextView? {
        if let editor = view as? ComposerTextView { return editor }
        return view.subviews.lazy.compactMap { findComposer(in: $0) }.first
    }

    @MainActor private static func transcriptColor(in host: NSView, dark: Bool) async throws -> String {
        func webViews(in view: NSView) -> [WKWebView] {
            (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap { webViews(in: $0) }
        }
        let mode = dark ? "dark" : "light"
        let script = """
            (() => {
                if (!document.querySelector('.transcript-scroll')) return null;
                const root = document.documentElement;
                const probe = document.createElement('span');
                probe.style.backgroundColor = 'var(--cds-surface-1)';
                document.body.appendChild(probe);
                const expected = getComputedStyle(probe).backgroundColor;
                probe.remove();
                return {mode: root.dataset.mode, actual: getComputedStyle(root).backgroundColor, expected,
                    inlineOverride: root.style.getPropertyValue('--transcript-page-bg')};
            })()
            """
        var observed: [String: String]?
        for _ in 0..<120 {
            for web in webViews(in: host) where !web.isHiddenOrHasHiddenAncestor {
                if let color = (try? await web.evaluateJavaScript(script)) as? [String: String] {
                    observed = color
                    if color["mode"] == mode, let actual = color["actual"], actual == color["expected"],
                       actual != "rgba(0, 0, 0, 0)", color["inlineOverride"] == "" { return actual }
                }
            }
            try await Task.sleep(for: .milliseconds(35))
        }
        throw RPCError("Transcript did not resolve its pinned CDS \(mode) canvas: \(observed ?? [:])")
    }

    @MainActor private static func waitFor(_ label: String, _ condition: () -> Bool) async throws {
        for _ in 0..<160 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw RPCError("Timed out waiting for \(label)")
    }

    @MainActor private static func capture(_ view: NSView, to path: URL? = nil) throws -> Data {
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw RPCError("Native view had no drawable bounds") }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw RPCError("Could not encode native frame") }
        if let path { try png.write(to: path, options: .atomic) }
        return png
    }

    private static func launchStatusPixels(_ png: Data) throws -> Data {
        guard let image = NSBitmapImageRep(data: png)?.cgImage else { throw RPCError("Could not decode the startup frame") }
        let region = CGRect(x: image.width / 4, y: image.height * 4 / 5, width: image.width / 2, height: image.height / 5)
        guard let crop = image.cropping(to: region),
              let pixelData = NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]) else {
            throw RPCError("Could not sample the status area")
        }
        return pixelData
    }

    @MainActor private static func sampleWorkspaceCanvas(_ png: Data, appearance: NSAppearance.Name) throws -> [String: [Int]] {
        func sample(_ png: Data) throws -> [Int] {
            guard let image = NSBitmapImageRep(data: png),
                  let color = image.colorAt(x: image.pixelsWide * 9 / 10, y: image.pixelsHigh / 40)?.usingColorSpace(.sRGB) else {
                throw RPCError("Could not sample the workspace canvas")
            }
            return [color.redComponent, color.greenComponent, color.blueComponent].map { Int(($0 * 255).rounded()) }
        }
        // Resolve the reference through the same native compositor and capture
        // color profile as the application, rather than comparing device pixels
        // directly with unrendered sRGB component literals.
        let reference = makeWindow(frame: NSRect(x: 0, y: 0, width: 800, height: 560))
        reference.appearance = NSAppearance(named: appearance)
        let canvas = NSHostingView(rootView: Theme.canvas)
        reference.contentView = canvas
        let rgb = try sample(png)
        let expected = try sample(capture(canvas))
        try require(zip(rgb, expected).allSatisfy { abs($0 - $1) <= 2 }, "Unexpected workspace canvas pixel \(rgb), expected \(expected)")
        return ["workspace": rgb, "themeReference": expected]
    }

    private static func require(_ value: Bool, _ message: String) throws {
        if !value { throw RPCError(message) }
    }
}

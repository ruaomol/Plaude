import AppKit
import SwiftUI
import ImageIO
import PiKit
import ScreenCaptureKit
import WebKit
@testable import Plaude

/// The gallery exercises production views and local fixture events. No Pi
/// request, account, desktop screenshot or capture of another app is involved.
@main struct WorkspaceArtwork {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do {
                try await check()
                app.terminate(nil)
            } catch {
                fputs("FAIL: \(error)\n", stderr)
                exit(1)
            }
        }
        app.run()
    }

    @MainActor static func check() async throws {
        func require(_ ok: Bool, _ message: String) throws {
            if !ok { throw RPCError(message) }
        }
        let art = try await DuetMarkArt.shared.value
        for (action, count) in [(DuetMarkArt.Clip.idle, 35), (.work, 20), (.write, 15), (.done, 19)] {
            let sequence = art.frames[action] ?? []
            try require(sequence.count == count && sequence.allSatisfy { !$0.shape.isEmpty && !$0.ink.isEmpty }, "Bad \(action) vectors")
        }
        for n in 0..<3 {
            let pose = DuetMark.Pose(activity: .welcome, step: n * 43 + 17, done: nil, reduced: false, art: art)
            let compact = DuetMark.Pose(activity: .idle, step: n * 43 + 17, done: nil, reduced: false, art: art)
            try require(compact.frame.shape == pose.frame.shape && compact.frame.ink == pose.frame.ink, "Header and welcome vectors diverged")
            try require(pose.reveal == 1 && art.captions.values.allSatisfy { $0[pose.line]?.isEmpty == false }, "Incomplete login captions")
        }
        for (activity, clip) in [(DuetMark.Activity.welcome, DuetMarkArt.Clip.idle), (.idle, .idle),
                                 (.work, .work), (.write, .write), (.idle, .done)] {
            let count = art.frames[clip]!.count
            for step in 0...(count * 2) {
                let pose = DuetMark.Pose(activity: activity, step: step, done: clip == .done ? step : nil, reduced: false, art: art)
                let expected = clip == .done && step >= count ? art.frame(.idle, step: step - count) : art.frame(clip, step: step)
                try require(pose.frame.ink == expected.ink && pose.frame.shape == expected.shape, "Wrong vector pair at \(clip) frame \(step)")
            }
        }
        let success = DuetMark.Playback(session: "a", activity: .idle, completion: .now)
        try require(success.justFinished(after: .init(session: "a", activity: .write, completion: nil)) &&
            !success.justFinished(after: .init(session: "b", activity: .work, completion: nil)) &&
            !success.justFinished(after: success), "Completion replayed for history")
        let suite = "plaude-artwork-" + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set("zh-CN", forKey: "interfaceLocale")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder); defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        store.workspace = folder.path
        store.mode = .duet
        store.isConnected = true
        store.isRunning = true
        try require(DuetMark.Activity.current(store, welcome: false) == .work, "Missing work state")
        store.transcript.items = [.init(kind: .assistant, text: "OK")]
        try require(DuetMark.Activity.current(store, welcome: false) == .write, "Missing writing state")
        store.isCancelling = true
        try require(DuetMark.Activity.current(store, welcome: false) == .waiting, "Cancellation remained active")
        store.isCancelling = false
        store.isRunning = false
        store.transcript = Transcript()
        try require(DuetMark.Activity.current(store, welcome: true) == .welcome, "Missing welcome state")
        for key in ["ObjectCodeMagnifier","funnel"] {
            let animation = await DotDrawingLibrary.shared.animation(key)
            try require(animation?.fps == 12 && animation?.frames.allSatisfy { !$0.ink.isEmpty } == true, key)
        }
        print("PASS: Duet vectors, captions, turn states and Code drawings")
        guard CommandLine.arguments.contains("--preview"), #available(macOS 14.4, *) else { return }
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false
        prefs.clawdSounds = false
        prefs.clawdVoice = false
        prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 40, y: 70, width: 1180, height: 700),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        try await Task.sleep(for: .milliseconds(500))
        guard let fixture = try await SCShareableContent.currentProcess.windows.first(where: { $0.windowID == UInt32(window.windowNumber) }) else {
            throw RPCError("Missing preview window")
        }
        let filter = SCContentFilter(desktopIndependentWindow: fixture)
        let config = SCStreamConfiguration()
        config.width = Int(filter.contentRect.width)
        config.height = Int(filter.contentRect.height)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let output = URL(fileURLWithPath: "Artifacts/workspace-artwork")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func frame() async throws -> CGImage {
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        func still(_ name: String) async throws {
            let image = try await frame()
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }
        func record(_ name: String, count: Int, action: (Int) -> Void) async throws {
            let url = output.appendingPathComponent(name + ".gif")
            guard let gif = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, count, nil) else { throw RPCError("GIF creation failed") }
            CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            let clock = ContinuousClock(), origin = clock.now
            for i in 0..<count {
                try await clock.sleep(until: origin.advanced(by: .milliseconds(83 * i)))
                action(i)
                let image = try await frame()
                CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: i == count-1 ? 0.7 : 0.083]] as CFDictionary)
            }
            try require(CGImageDestinationFinalize(gif), "Could not finalize preview")
        }
        try await Task.sleep(for: .milliseconds(950))
        try await still("duet")
        prefs.motion = "reduced"
        try await Task.sleep(for: .milliseconds(320))
        try await still("duet-reduced")
        prefs.motion = "system"
        store.sessionID = "example-duet"
        try await Task.sleep(for: .milliseconds(140))
        try await record("duet", count: 184) { i in
            switch i {
            case 125:
                store.transcript.user("帮我规划下周的安排。")
                store.isRunning = true
            case 144: store.transcript.items.append(.init(kind: .assistant, text: "先把已经确定的日程排进去。"))
            case 159:
                store.lastStopReason = "end_turn"
                store.lastCompletedAt = .now
                store.isRunning = false
            default: break
            }
        }
        try await still("duet-header")
        try await record("duet-channel", count: 128) { _ in }
        prefs.appearance = "dark"
        window.appearance = NSAppearance(named: .darkAqua)
        store.transcript = Transcript()
        try await Task.sleep(for: .seconds(1.4))
        try await still("duet-dark")
        prefs.appearance = "light"
        window.appearance = NSAppearance(named: .aqua)
        store.sessionID = nil
        store.mode = .bot
        try await Task.sleep(for: .milliseconds(450))
        try await record("code", count: 72) { i in
            switch i {
            case 0: store.switchMode(.code)
            case 24: store.showCodeEnvironment = true
            case 63: store.showCodeEnvironment = false
            default: break
            }
        }
        try await still("code")
        print("PASS: own-window Duet and Code recordings at \(output.path)")
    }
}

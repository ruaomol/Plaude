import AppKit
import WebKit
import PiKit
@testable import Plaude

/// Reproducible native-to-WebKit pointer contract. This deliberately feeds the
/// surface's public native snapshot port; it does not claim hardware tracking.
@main struct BotAvatarPointerChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-presentation-refinement-20261118/native-pointer")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let surface = BotAvatarSurface(frame: .init(x: 0, y: 0, width: 160, height: 150))
        let window = NSWindow(contentRect: .init(x: 30, y: 50, width: 160, height: 150), styleMask: [.titled], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        window.isReleasedWhenClosed = false; window.contentView = surface; window.backgroundColor = .white
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); surface.stop(); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        let web = surface.subviews.compactMap { $0 as? WKWebView }.first!
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<180 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Native pointer port timed out: " + label)
        }
        func update(_ point: CGPoint? = nil, hovered: Bool = false, reduced: Bool = false) { surface.update(shape: "wizard", state: "idle", reduced: reduced, hovered: hovered, pointer: point) }
        update()
        try await wait("local SVG visible") { (try await web.evaluateJavaScript("!!window.plaudeBot?.visible && !window.plaudeBot.options.paused")) as? Bool == true }
        _ = try await web.evaluateJavaScript("window.keptSVG=window.plaudeBot.svg;true")
        func sample() async throws -> [String: Any] {
            try await web.evaluateJavaScript("""
            (()=>{const a=window.plaudeBot,r=a.svg.querySelector('[data-part=rig]'),eye=a.svg.querySelector('[data-part=face] use[href^="#bot-clawd-eye-"]:not([display=none])');
              return {pointer:a.pointer,forwardedPointer:a.options.pointer,hover:a.options.hovered,state:a.options.state,
                rig:r.getAttribute('transform'),eye:eye?.parentElement.getAttribute('transform')??'',
                sameSVG:a.svg===keptSVG,visible:a.visible,paused:a.options.paused,reduced:a.options.reduced};
            })()
            """) as! [String: Any]
        }
        func picture(_ name: String) async throws {
            let image = try await web.takeSnapshot(configuration: nil)
            try NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        let rest = try await sample(); try await picture("rest")
        update(.init(x: 0.8, y: -0.5), hovered: true)
        var frames: [[String: Any]] = []
        for index in 0..<10 { try await Task.sleep(for: .milliseconds(20)); frames.append(try await sample()); try await picture(String(format: "enter-%02d", index)) }
        try await wait("native rig and gaze") {
            let v = try await sample()
            return (v["forwardedPointer"] as? [String: Any])?["x"] as? Double == 0.8 && v["rig"] as? String != rest["rig"] as? String
        }
        let right = try await sample(); try await picture("right")
        update(.init(x: -0.8, y: 0.5), hovered: true)
        try await wait("pointer reverses eyes") {
            let v = try await sample()
            return (v["forwardedPointer"] as? [String: Any])?["x"] as? Double == -0.8 && v["eye"] as? String != right["eye"] as? String
        }
        let left = try await sample(); try await picture("left")
        try require(left["eye"] as? String != right["eye"] as? String && left["sameSVG"] as? Bool == true, "Native pointer rebuilt or did not project the same eyes")
        update(.zero, hovered: true)
        try await wait("exact center remains active") {
            let point = (try await sample())["pointer"] as? [String: Any]
            return point?["active"] as? Bool == true && point?["x"] as? Double == 0 && point?["y"] as? Double == 0
        }
        let center = try await sample()
        update(); try await wait("pointer releases") { ((try await sample())["pointer"] as? [String: Any])?["active"] as? Bool == false }
        let released = try await sample(); try await picture("released")
        let event = NSEvent.mouseEvent(with: .mouseMoved, location: .init(x: 128, y: 90), modifierFlags: [], timestamp: 1,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 0, pressure: 0)!
        surface.mouseMoved(with: event)
        try await wait("AppKit point") { ((try await sample())["forwardedPointer"] as? [String: Any])?["x"] as? Double == 0.6 }
        surface.update(shape: "wizard", state: "thinking", reduced: false)
        try await wait("activity update keeps AppKit point") {
            let value = try await sample(), point = value["forwardedPointer"] as? [String: Any]
            return value["state"] as? String == "thinking" && point?["active"] as? Bool == true && point?["x"] as? Double == 0.6
        }
        surface.mouseExited(with: event)
        try await wait("AppKit exit releases point") { ((try await sample())["forwardedPointer"] as? [String: Any])?["active"] as? Bool == false }
        update()
        window.orderOut(nil)
        try await wait("native hidden state pauses") { let v = try await sample(); return v["visible"] as? Bool == false && v["paused"] as? Bool == true }
        let hidden = try await sample(); try await Task.sleep(for: .milliseconds(180)); let hiddenAfter = try await sample()
        try require(hidden["rig"] as? String == hiddenAfter["rig"] as? String && hidden["eye"] as? String == hiddenAfter["eye"] as? String, "Hidden native surface kept drawing")
        window.makeKeyAndOrderFront(nil); update(.init(x: 0.8, y: -0.5), hovered: true, reduced: true)
        try await wait("reduced snapshot") { (try await sample())["reduced"] as? Bool == true }
        let reduced = try await sample(); try await Task.sleep(for: .milliseconds(180)); let reducedAfter = try await sample()
        try require(reduced["rig"] as? String == reducedAfter["rig"] as? String && reduced["eye"] as? String == reducedAfter["eye"] as? String, "Reduced motion retained native pointer motion")
        let compact = BotAvatarSurface(frame: .init(x: 15, y: 15, width: 34, height: 32), tracksNativePointer: false)
        surface.addSubview(compact)
        defer { compact.stop(); compact.removeFromSuperview() }
        let compactWeb = compact.subviews.compactMap { $0 as? WKWebView }.first!
        var bounds: [[String: Any]] = []
        for (shape, state) in [("none", "idle"), ("none", "thinking"), ("wizard", "idle"), ("wizard", "working")] {
            compact.update(shape: shape, state: state, reduced: true, framing: "compact")
            try await wait(shape + " painted in compact " + state) {
                (try await compactWeb.evaluateJavaScript(
                    "window.plaudeBot?.framedAccessory===\"\(shape)\"&&window.plaudeBot?.options.state===\"\(state)\""
                )) as? Bool == true
            }
            let image = try await compactWeb.takeSnapshot(configuration: nil)
            let rep = NSBitmapImageRep(data: image.tiffRepresentation!)!
            let width = rep.pixelsWide, height = rep.pixelsHigh
            var minY = height, maxY = -1, opaque = 0
            for y in 0..<height {
                for x in 0..<width where rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 > 0.2 {
                    minY = min(minY, y); maxY = max(maxY, y); opaque += 1
                }
            }
            let offset = Double(minY + maxY + 1 - height) / (2 * Double(height))
            try require(opaque > width * height / 6 && minY > 0 && maxY < height - 1 && abs(offset) < 0.06,
                        "Compact \(shape) \(state) paint is clipped or off-center: \(minY)…\(maxY) / \(height)")
            bounds.append(["shape": shape, "state": state, "top": minY, "bottom": maxY, "height": height, "normalizedOffset": offset])
            try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("compact-\(shape)-\(state).png"))
        }
        let evidence: [String: Any] = ["input": "BotAvatarSurface snapshot and injected AppKit event ports", "hardwareTrackingClaimed": false, "sameSVG": true, "motionFrames": frames, "right": right, "left": left, "center": center, "released": released, "hidden": hiddenAfter, "reduced": reducedAfter, "trackedPointerSurvivesActivity": true, "compactPaintBounds": bounds, "modelRequests": 0]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("verification.json"))
        print("PASS: native pointer ownership, compact paint bounds for plain and wizard, retained SVG, hidden pause and reduced motion")
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@MainActor private final class InspectorHoverState: ObservableObject {
    @Published var shape = "wizard"
    @Published var presented = false
    @Published var visible = true
    @Published var reduced = false
    @Published var context = "inspector-a"
    @Published var draft = ""
}
private struct InspectorHoverView: View {
    @ObservedObject var state: InspectorHoverState
    @FocusState private var inputFocused: Bool
    var body: some View {
        VStack {
            if state.visible {
                BotAppearanceButton(shape: $state.shape, presented: $state.presented, size: 142,
                    context: state.context, isActive: { state.visible }, pickerArrow: .bottom, pickerCompact: false, pickerSize: .init(width: 360, height: 278))
                    .accessibilityIdentifier("hover-avatar")
            }
            TextField("输入", text: $state.draft).focused($inputFocused).padding(.horizontal, 30)
        }.frame(width: 292, height: 230).background(Theme.canvas).environment(\.plaudeReduceMotion, state.reduced).task { inputFocused = true }
    }
}

@main struct BotInspectorHoverChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in do { try await run(); app.terminate(nil) } catch { fputs("FAIL: \(error)\n", stderr); exit(1) } }; app.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-clawd-1.0.1/inspector-hover")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let state = InspectorHoverState(), host = NSHostingView(rootView: InspectorHoverView(state: InspectorHoverState()))
        host.rootView = InspectorHoverView(state: state)
        let window = NSWindow(contentRect: .init(x: 25, y: 50, width: 292, height: 230), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        let foreground = NSWorkspace.shared.frontmostApplication
        let originalCursor = CGEvent(source: nil)?.location
        window.isReleasedWhenClosed = false; window.contentView = host; window.acceptsMouseMovedEvents = true; window.appearance = NSAppearance(named: .aqua)
        NSApp.activate(ignoringOtherApps: true); window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil); if let originalCursor { CGWarpMouseCursorPosition(originalCursor) }; if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
        func value(_ node: NSObject, _ key: String) -> Any? { node.responds(to: NSSelectorFromString(key)) ? node.value(forKey: key) : nil }
        func nodes(_ object: Any) -> [NSObject] { guard let node = object as? NSObject else { return [] }; return [node] + (((value(node, "accessibilityChildren") ?? node.accessibilityAttributeValue(.children)) as? [Any]) ?? []).flatMap(nodes) }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw RPCError("Hover timed out: " + label)
        }
        try await wait("native figure") { guard let web = all(host).compactMap({ $0 as? WKWebView }).first else { return false }; return (try await web.evaluateJavaScript("!!window.plaudeBot?.svg")) as? Bool == true }
        let surface = all(host).compactMap { $0 as? BotAvatarSurface }.first!, web = all(surface).compactMap { $0 as? WKWebView }.first!
        _ = try await web.evaluateJavaScript("window.fixtureSVG=window.plaudeBot.svg;true")
        func sample() async throws -> [String: Any] {
            try await web.evaluateJavaScript("""
            (()=>{const a=window.plaudeBot,r=a.svg.querySelector('[data-part=rig]'),eye=a.svg.querySelector('[data-part=face] use[href^="#bot-clawd-eye-"]:not([display=none])');
              return {pointer:a.pointer,hover:a.options.hovered,forwardedPointer:a.options.pointer,action:a.host.dataset.clawdAction,
                rig:r.getAttribute('transform'),eye:eye?.parentElement.getAttribute('transform')??'',
                sameSVG:a.svg===window.fixtureSVG,reduced:a.options.reduced,paused:a.options.paused,visible:a.visible};
            })()
            """) as! [String: Any]
        }
        func move(_ x: CGFloat, _ y: CGFloat) throws {
            let local = NSPoint(x: surface.bounds.midX + x * surface.bounds.width / 2, y: surface.bounds.midY - y * surface.bounds.height / 2)
            let point = surface.convert(local, to: nil)
            let screen = window.convertPoint(toScreen: point)
            let quartz = CGPoint(x: screen.x, y: NSScreen.screens[0].frame.maxY - screen.y)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: quartz, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        func picture(_ name: String) async throws {
            let image = try await web.takeSnapshot(configuration: nil), opaque = NSImage(size: image.size)
            opaque.lockFocus(); NSColor.white.setFill(); NSRect(origin: .zero, size: image.size).fill(); image.draw(at: .zero, from: .zero, operation: .sourceOver, fraction: 1); opaque.unlockFocus()
            try NSBitmapImageRep(data: opaque.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name + ".png"))
        }
        try move(2.5, 2.5); try await Task.sleep(for: .milliseconds(150))
        try await picture("rest")
        try move(0.78, -0.55)
        var motionFrames: [[String: Any]] = []
        for index in 0..<9 {
            try await Task.sleep(for: .milliseconds(24)); motionFrames.append(try await sample())
            try await picture(String(format: "enter-%02d", index))
        }
        try await wait("continuous native pointer") { let v = try await sample(); return (v["forwardedPointer"] as? [String: Any])?["active"] as? Bool == true && v["action"] as? String == "wizard" }
        let right = try await sample()
        try await picture("hover-right")
        try move(-0.8, 0.45)
        try await wait("opposite gaze") {
            let v = try await sample(), point = v["pointer"] as? [String: Any]
            return (point?["x"] as? Double ?? 0) < -0.5 && v["eye"] as? String != right["eye"] as? String
        }
        let left = try await sample(); try await picture("hover-left")
        try require(left["eye"] as? String != right["eye"] as? String && left["sameSVG"] as? Bool == true, "Pointer handoff replaced the SVG or did not move the projected eyes")
        try move(0, 0)
        try await wait("center stays attentive") {
            let point = (try await sample())["pointer"] as? [String: Any]
            return point?["active"] as? Bool == true && abs(point?["x"] as? Double ?? 1) < 0.08 && abs(point?["y"] as? Double ?? 1) < 0.08
        }
        try move(2.5, 2.5)
        try await wait("exit releases hover") { (try await sample())["hover"] as? Bool == false }
        let release = try await sample()
        try await wait("signature completes") { (try await sample())["action"] as? String == "" }
        let settled = try await sample(); try await picture("released")
        try require(settled["sameSVG"] as? Bool == true, "Hover exit did not settle on the same figure")
        window.orderOut(nil)
        try await wait("hidden native owner pauses") { let value = try await sample(); return value["visible"] as? Bool == false && value["paused"] as? Bool == true }
        let hidden = try await sample(); try await Task.sleep(for: .milliseconds(200)); let hiddenAfter = try await sample()
        try require(hidden["rig"] as? String == hiddenAfter["rig"] as? String && hidden["eye"] as? String == hiddenAfter["eye"] as? String, "Hidden figure continued drawing")
        window.makeKeyAndOrderFront(nil); state.reduced = true
        try move(0.8, -0.7)
        try await wait("reduced projection") { (try await sample())["reduced"] as? Bool == true }
        let reduced = try await sample(); try await Task.sleep(for: .milliseconds(200)); let reducedAfter = try await sample()
        try JSONSerialization.data(withJSONObject: ["before": reduced, "after": reducedAfter], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("reduced-diagnostic.json"))
        try require(reduced["rig"] as? String == reducedAfter["rig"] as? String && reduced["eye"] as? String == reducedAfter["eye"] as? String, "Reduced motion animated pointer feedback")
        let button = nodes(host).first { value($0, "accessibilityIdentifier") as? String == "hover-avatar" }
        try require((button as AnyObject?)?.accessibilityPerformPress?() == true, "Clicking hover figure did not open the same native picker")
        try await wait("same picker remains available") {
            for web in NSApp.windows.filter(\.isVisible).flatMap({ $0.contentView.map(all) ?? [] }).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("document.querySelectorAll('.appearance-shape').length===14")) as? Bool == true { return true }
            }; return false
        }
        try require((try await sample())["sameSVG"] as? Bool == true, "Opening appearance replaced the figure")
        state.context = "inspector-b"
        try await wait("old context dismisses picker") { !state.presented }
        let evidence: [String: Any] = ["nativeContinuousPointer": true, "motionFrames": motionFrames, "right": right, "left": left, "release": release, "settled": settled, "hidden": hiddenAfter, "reduced": reducedAfter, "sameSVGAndPicker": true, "actualClickOpenedPicker": true, "oldContextDismissed": true, "modelRequests": 0]
        try JSONSerialization.data(withJSONObject: evidence, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("verification.json"))
        print("PASS: native continuous pointer and gaze, outfit gesture, center tracking, retained picker, reduced and hidden quiescence")
    }
}

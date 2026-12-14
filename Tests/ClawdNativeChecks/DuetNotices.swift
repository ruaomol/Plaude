import AppKit
import SwiftUI
import ImageIO
import PiKit
import ScreenCaptureKit
import WebKit
@testable import Plaude

/// The gallery exercises production views and local fixture events. No Pi
/// request, account, desktop screenshot or capture of another app is involved.
@main struct DuetNotices {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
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
        store.dot.panelOpen = false
        guard #available(macOS 14.4, *) else { return }
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.desktopClawdEnabled = false
        prefs.clawdSounds = false
        prefs.clawdVoice = false
        prefs.appearance = "light"
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 40, y: 70, width: 1200, height: 810),
                              styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = host
        window.appearance = NSAppearance(named: .aqua)
        window.orderFrontRegardless()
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
        let output = URL(fileURLWithPath: ".build/quiet-notices")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        func frame() async throws -> CGImage {
            try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        }
        func still(_ name: String) async throws {
            let image = try await frame()
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent(name + ".png"))
        }

        func notice(_ text: String, status: String) -> PotsJob {
            let id = UUID().uuidString
            return PotsJob(.object(["id": .string(id), "kind": .string("dot"), "target": .string("main"),
                "title": .string(text), "session": .string("fixture-" + id), "status": .string(status),
                "at": .number(1_000), "run": .number(1), "unread": .bool(true)]))!
        }
        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            let children = (node.responds(to: NSSelectorFromString("accessibilityChildren"))
                ? node.value(forKey: "accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any]
            return [node] + (children ?? []).flatMap(nodes)
        }
        func node(_ id: String) -> NSObject? {
            nodes(window).first { $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) &&
                $0.value(forKey: "accessibilityIdentifier") as? String == id }
        }
        func press(_ id: String) throws {
            guard let button = node(id), (button as AnyObject).accessibilityPerformPress?() == true else {
                throw RPCError("Missing notice control: " + id)
            }
        }
        func settle() async throws { try await Task.sleep(for: .milliseconds(460)) }
        let first = notice("整理会议纪要，列出本周需要跟进的三件事", status: "done")
        let second = notice("汇总产品反馈", status: "review")
        let third = notice("检查下周的日程冲突", status: "failed")
        try await settle()
        store.potsJobs = [first]
        try await settle()
        guard node("pots.attention.open." + first.token) != nil else { throw RPCError("Missing initial notice") }
        func assertBadge(_ name: String) async throws {
            let image = try await frame()
            guard let control = node("pots.attention.open." + first.token),
                  let value = control.value(forKey:"accessibilityFrame") as? NSValue else { throw RPCError("Missing notice icon bounds") }
            let button = value.rectValue
            let sx = CGFloat(image.width) / window.frame.width, sy = CGFloat(image.height) / window.frame.height
            let bounds = CGRect(x: (button.minX-window.frame.minX)*sx, y: (window.frame.maxY-button.maxY)*sy,
                                width: 36*sx, height: 36*sy).integral
            guard let tile = image.cropping(to: bounds) else { throw RPCError("Missing notification badge pixels") }
            let bitmap = NSBitmapImageRep(cgImage: tile)
            var clay = 0, ink = 0, paper = 0
            for y in 0..<bitmap.pixelsHigh { for x in 0..<bitmap.pixelsWide {
                guard let c = bitmap.colorAt(x:x,y:y)?.usingColorSpace(.deviceRGB) else { continue }
                if c.redComponent > 0.67 && c.greenComponent > 0.27 && c.greenComponent < 0.60 && c.blueComponent < 0.51
                    && c.redComponent-c.greenComponent > 0.25 { clay += 1 }
                if max(c.redComponent,c.greenComponent,c.blueComponent) < 0.15 { ink += 1 }
                if min(c.redComponent,c.greenComponent,c.blueComponent) > 0.9 { paper += 1 }
            }}
            let area = bitmap.pixelsWide * bitmap.pixelsHigh
            if name == "badge-dark" {
                // These samples were inside the old rounded square, but are
                // clearly outside the new circle. All should match the dark card.
                let span = min(bitmap.pixelsWide, bitmap.pixelsHigh)
                let inset = max(2, Int(Double(span) * 0.10))
                for x in [inset, bitmap.pixelsWide - 1 - inset] {
                    for y in [inset, bitmap.pixelsHigh - 1 - inset] {
                        guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                              max(c.redComponent, c.greenComponent, c.blueComponent) < 0.55
                        else { throw RPCError("Duet avatar corner still draws a tile at \(x), \(y)") }
                    }
                }
            }
            guard clay*100 > area*14, ink*100 > area, paper*100 > area*18 else {
                throw RPCError("Expected the full-color Duet badge, found clay/ink/paper \(clay)/\(ink)/\(paper) in \(bounds)")
            }
            try NSBitmapImageRep(cgImage: image).representation(using:.png,properties:[:])?.write(to:output.appendingPathComponent(name+".png"))
        }
        try await assertBadge("badge-light")
        prefs.appearance = "dark"; window.appearance = NSAppearance(named:.darkAqua)
        try await settle()
        try await assertBadge("badge-dark")
        prefs.appearance = "light"; window.appearance = NSAppearance(named:.aqua)
        try await settle()
        store.potsJobs = [first, second, third]
        try await settle()
        try await still("stack")
        try press("pots.attention.expand")
        try await settle()
        guard node("pots.attention.open." + third.token) != nil else { throw RPCError("Missing third notice") }
        try await still("expanded")
        try press("pots.attention.expand")
        try await settle()
        prefs.motion = "reduced"
        store.potsDismissed.insert(first.token)
        try await settle()
        guard node("pots.attention.open." + second.token) != nil, node("pots.attention.open." + first.token) == nil
            else { throw RPCError("Stale notice") }
        store.showSearch = true
        try await settle()
        guard node("pots.attention.open." + second.token) == nil else { throw RPCError("Notice covered search") }
        store.showSearch = false
        store.potsJobs = []
        try await settle()
        guard node("pots.attention.expand") == nil else { throw RPCError("Empty stack") }
        print("PASS: RootView Duet notices appeared, stacked, expanded, collapsed and cleared with search and motion preferences.")
    }
}

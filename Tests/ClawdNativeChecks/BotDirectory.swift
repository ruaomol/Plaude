import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct DirectoryChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; NSApp.run()
    }

    @MainActor static func run() async throws {
        let folder = URL(fileURLWithPath: "Artifacts/bot-directory", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "plaude.directory." + UUID().uuidString, defaults = UserDefaults(suiteName:suite)!
        let index = folder.appendingPathComponent(suite + ".json")
        let store = AppStore(starting:false, defaults:defaults, sessionIndexURL:index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName:suite); try? FileManager.default.removeItem(at:index) }
        let preferences = InterfacePreferences(defaults: defaults)
        store.setInterfaceLocale("zh-CN")
        store.mode = .bot; store.page = .botTeam; store.isConnected = true
        var roster = false
        store.botTransport = { _ in
            guard roster else { return .object(["bots":.array([]),"rooms":.array([])]) }
            let contacts = [("小满","资料研究","beanie"), ("苏木","设计与插画","flower"), ("阿衡","代码审阅","headphones"), ("白露","文稿编辑","cat")]
            let bots = contacts.map { name, role, shape in
                JSON.object(["id":.string(name), "name":.string(name),"role":.string(role),"sessionID":.string("s-"+name),
                             "avatarShape":.string(shape),"revision":.string("1")])
            }
            let room = JSON.object(["id":.string("r"), "name":.string("产品周报"), "memberIDs":.array([.string("小满"),.string("白露")]),"revision":.string("1")])
            let task = JSON.object(["id":.string("t"),"roomID":.string("r"),"targetID":.string("白露"),"status":.string("running"),"updatedAt":.number(Date.now.timeIntervalSince1970-50)])
            let delivery = JSON.object(["id":.string("l"),"sourceID":.string("苏木"),"targetID":.string("小满"),"status":.string("settled"),"updatedAt":.number(Date.now.timeIntervalSince1970-3600)])
            return .object(["bots":.array(bots),"rooms":.array([room]),"links":.array([delivery]),"tasks":.array([task])])
        }
        let frame = NSRect(x:0,y:0,width:948,height:626)
        let host = NSHostingView(rootView: BotWorkspaceView().environmentObject(store).environmentObject(preferences)
            .environment(\.plaudeContentWidth,frame.width).environment(\.locale,Locale(identifier:"zh-CN")))
        host.frame = frame
        let window = NSWindow(contentRect:frame, styleMask:.borderless, backing:.buffered, defer:false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:.aqua)
        window.contentView = host
        window.setFrameOrigin(NSPoint(x:-5000,y:-5000))
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        func webViews(_ view: NSView) -> [WKWebView] {
            if let view = view as? WKWebView { return [view] }
            return view.subviews.flatMap(webViews)
        }
        func snapshot(_ name:String, count:Int) async throws {
            try await Task.sleep(for:.milliseconds(850))
            host.layoutSubtreeIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in:host.bounds) else { throw RPCError("No view") }
            host.cacheDisplay(in:host.bounds, to:bitmap)
            let web = webViews(host)
            guard web.count == count else { throw RPCError("Missing portraits in \(name) got \(web.count)") }
            for view in web {
                let rect = view.convert(view.bounds,to:host)
                guard host.bounds.contains(rect) else { throw RPCError("Offscreen portrait \(rect)") }
                let image = try await view.takeSnapshot(configuration:nil)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:bitmap)
                image.draw(in:NSRect(x:rect.minX,y:host.isFlipped ? host.bounds.height - rect.maxY : rect.minY,width:rect.width,height:rect.height))
                NSGraphicsContext.restoreGraphicsState()
            }
            try bitmap.representation(using:.png,properties:[:])?.write(to:folder.appendingPathComponent(name+".png"))
        }
        try await snapshot("team-empty",count:3)
        store.page = .botTasks
        try await snapshot("activity-empty",count:2)
        roster = true
        await store.refreshBotTeam()
        try await snapshot("activity",count:2)
        store.page = .botTeam
        try await snapshot("team",count:5)
        window.appearance = NSAppearance(named:.darkAqua)
        window.setContentSize(NSSize(width:540,height:650))
        store.page = .botTasks
        try await snapshot("compact",count:2)
        print("PASS: native directory views, empty and populated teams and activity, compact dark activity")
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct CodeSidebarHistoryChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-policy-and-code-sidebar")
        let suite = "plaude.code-history." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        let index = output.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        store.mode = .code; store.isConnected = true
        let host = NSHostingView(rootView: SidebarWebSurface().environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 288, height: 740), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderFront(nil)
        defer { window.orderOut(nil); store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func require(_ yes: Bool, _ message: String) throws { if !yes { throw RPCError(message) } }
        func wait(_ message: String, _ check: () async throws -> Bool) async throws {
            for _ in 0..<200 { if (try? await check()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Timed out: " + message)
        }
        var surface: WKWebView?
        try await wait("production sidebar") {
            surface = views(host).compactMap { $0 as? WKWebView }.first
            return (try await surface?.evaluateJavaScript("!!document.querySelector('.desktop-code-nav')")) as? Bool == true
        }
        let web = surface!, now = Date.now.timeIntervalSince1970
        func row(_ id: String, _ title: String, _ extra: [String: Any] = [:]) -> [String: Any] {
            var row: [String: Any] = ["id": id, "title": title, "type": "code", "updatedAt": now, "createdAt": now, "pinned": false, "running": false, "awaiting": false, "unread": false]
            row.merge(extra) { _, next in next }; return row
        }
        var snapshot: [String: Any] = ["scene": "sidebar", "mode": "code", "page": "conversation", "profile": store.profile, "locale": "zh-CN", "dark": false, "reducedMotion": false, "connected": true, "disabled": false, "selectedID": "parent", "settings": ["group": "project", "sort": "recency"], "projects": [["path": "/tmp/plaude-project", "name": "Plaude"]], "sections": ["界面优化"], "sessions": [
            row("parent", "重构桌面协作与通话过渡", ["project": "/tmp/plaude-project", "pinned": true, "running": true]),
            row("child", "角色动画与焦点", ["project": "/tmp/plaude-project", "workParentID": "parent", "unread": true]),
            row("grandchild", "验证输入法与附件保留", ["project": "/tmp/plaude-project", "workParentID": "child"]),
            row("approval", "检查构建与发布", ["group": "界面优化", "awaiting": true, "running": true]),
            row("idle", "同步窗口与工具状态"), row("bot", "小橙", ["type": "bot"]), row("chat", "日常对话", ["type": "chat"])
        ]]
        func update() async throws { _ = try await web.callAsyncJavaScript("window.plaudeSidebarUpdate(snapshot);return true", arguments: ["snapshot": snapshot], in: nil, contentWorld: .page) }
        func check(_ script: String, _ message: String) async throws { try require((try await web.evaluateJavaScript(script)) as? Bool == true, message) }
        func capture(_ name: String) async throws {
            try await Task.sleep(for: .milliseconds(240))
            let image = try await web.takeSnapshot(configuration: nil)
            // The production WK surface is transparent over the native sidebar.
            // Include that real Theme surface when exporting its isolated frame.
            let composed = NSImage(size: image.size); composed.lockFocus()
            let appearance = NSAppearance(named: snapshot["dark"] as? Bool == true ? .darkAqua : .aqua)!
            appearance.performAsCurrentDrawingAppearance { NSColor(Theme.sidebar).setFill(); NSRect(origin: .zero, size: image.size).fill() }
            image.draw(in: NSRect(origin: .zero, size: image.size)); composed.unlockFocus()
            let bitmap = NSBitmapImageRep(data: composed.tiffRepresentation!)!
            try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
        }
        try await update()
        do {
            try await wait("all real original history slots") { (try await web.evaluateJavaScript("document.querySelectorAll('[data-session-id]').length===7 && document.querySelectorAll('.desktop-code-group-icon').length>=4")) as? Bool == true }
        } catch {
            print(try await web.evaluateJavaScript("JSON.stringify({text:document.body.innerText.slice(0,900),rows:[...document.querySelectorAll('[data-session-id]')].map(e=>e.dataset.sessionId),groups:document.querySelectorAll('.desktop-code-group-icon').length})"))
            throw error
        }
        try await check("document.querySelector('[data-session-id=parent] .sidebar-history-mark').dataset.state==='running' && !!document.querySelector('[data-session-id=parent] .desktop-history-pin')", "Pin hid the actual running state")
        try await check("document.querySelector('[data-session-id=approval] .sidebar-history-mark').dataset.state==='awaiting' && document.querySelector('[data-session-id=child] .sidebar-history-mark').dataset.state==='unread'", "Confirmation/unread priority was lost")
        try await check("document.querySelectorAll('.desktop-code-children .desktop-code-children [data-session-id=grandchild]').length===1 && !document.querySelector('button button')", "Hierarchy or interactive DOM is broken")
        try await check("(()=>{const b=document.querySelector('[data-session-id=parent]').closest('[data-row]').querySelector('[aria-expanded]');return b&&getComputedStyle(b.parentElement).opacity==='1'&&getComputedStyle(b.parentElement).pointerEvents!=='none'})()", "Branch disclosure is hidden at rest")
        try await capture("code-history-light.png")
        _ = try await web.evaluateJavaScript("document.querySelector('[data-session-id=parent]').closest('[data-row]').querySelector('[aria-expanded]').click();true")
        try await wait("collapsed child branch") { (try await web.evaluateJavaScript("!document.querySelector('[data-session-id=child]')")) as? Bool == true }
        try await check("!!document.querySelector('[data-session-id=parent][aria-label=\"重构桌面协作与通话过渡\"]')", "Disclosure click navigated the parent")
        snapshot["selectedID"] = "grandchild"; try await update()
        try await wait("selected descendant restores ancestors") { (try await web.evaluateJavaScript("!!document.querySelector('[data-session-id=grandchild]')")) as? Bool == true }
        window.setContentSize(.init(width: 200, height: 640)); try await Task.sleep(for: .milliseconds(150))
        try await check("document.documentElement.scrollWidth<=innerWidth+1 && [...document.querySelectorAll('[data-session-id]')].every(e=>{const r=e.getBoundingClientRect();return r.left>=0&&r.right<=innerWidth+1})", "Narrow history rows overflow")
        try await capture("code-history-narrow.png")
        snapshot["dark"] = true; snapshot["reducedMotion"] = true; try await update()
        window.setContentSize(.init(width: 288, height: 740))
        try await wait("reduced history transition") { (try await web.evaluateJavaScript("document.documentElement.dataset.reducedMotion==='true' && getComputedStyle(document.querySelector('.desktop-code-children')).animationName==='none'")) as? Bool == true }
        try await capture("code-history-dark-reduced.png")
        let report: [String: Any] = ["passed": true, "scope": "Production WebKit/original CDS components; controlled history projection", "states": ["running", "awaiting", "unread", "settled"], "pinRetainsStatus": true, "nestedDisclosure": true, "selectedDescendantRestoresAncestors": true, "narrowWidth": 200, "darkAndReduced": true, "physicalHoverAutomated": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("code-history.json"))
        print("PASS: Original Code history rows, status/pin slots, nested children, disclosure, selection, 200pt bounds, dark and reduced motion")
    }
}

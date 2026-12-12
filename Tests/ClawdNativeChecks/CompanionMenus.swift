import AppKit
import SwiftUI
import WebKit
@testable import Plaude

@main struct CompanionMenuChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; app.run()
    }
    @MainActor static func run() async throws {
        let store = AppStore(starting: false)
        var selected = ""
        let button = ReferenceMenuButton(accessibilityLabel: "翻译目标语言", items: [.init(id: "zh", title: "中文", checked: true), .init(id: "en", title: "English", checked: false)], minimumWidth: 130, presentation: .sourceWindow, onSelect: { selected = $0 }) {
            Text("翻译目标语言").frame(width: 150, height: 30)
        }.accessibilityIdentifier("companion.translation.menu").environmentObject(store)
        let host = NSHostingView(rootView: button)
        let window = NSPanel(contentRect: CGRect(x: 160, y: 180, width: 340, height: 180), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 340, height: 180)), editor = NSTextView(frame: CGRect(x: 20, y: 15, width: 260, height: 65))
        editor.string = "保留桌宠草稿"; host.frame = CGRect(x: 20, y: 100, width: 260, height: 40)
        root.addSubview(editor); root.addSubview(host); window.contentView = root; window.makeKeyAndOrderFront(nil); window.makeFirstResponder(editor)
        let portal = NSHostingView(rootView: SidebarWebSurface(role: "popup").environmentObject(store))
        let main = NSWindow(contentRect: CGRect(x: 550, y: 180, width: 480, height: 350), styleMask: [.borderless], backing: .buffered, defer: false)
        main.isReleasedWhenClosed = false; main.contentView = portal; main.orderFrontRegardless()
        defer { store.referenceMenu = nil; window.orderOut(nil); main.orderOut(nil) }
        func wait(_ label: String, _ check: () -> Bool) async throws {
            for _ in 0..<300 { if check() { return }; try await Task.sleep(for: .milliseconds(20)) }
            throw NSError(domain: label, code: 1)
        }
        func nodes(_ object: Any) -> [NSObject] {
            guard let node = object as? NSObject else { return [] }
            let children = (node.responds(to: NSSelectorFromString("accessibilityChildren")) ? node.value(forKey: "accessibilityChildren") : node.accessibilityAttributeValue(.children)) as? [Any]
            return [node] + (children ?? []).flatMap(nodes)
        }
        func webs(_ view: NSView) -> [WKWebView] { (view as? WKWebView).map { [$0] } ?? view.subviews.flatMap(webs) }
        NSApp.activate(ignoringOtherApps: true)
        try await Task.sleep(for: .milliseconds(500))
        guard let trigger = nodes(window).first(where: { $0.responds(to: NSSelectorFromString("accessibilityIdentifier")) && $0.value(forKey: "accessibilityIdentifier") as? String == "companion.translation.menu" }) else { throw NSError(domain: "Source menu button missing", code: 1) }
        precondition((trigger as AnyObject).accessibilityPerformPress?() == true)
        try await wait("detached child", { window.childWindows?.contains(where: { $0.isVisible }) == true })
        let panel = window.childWindows!.first(where: { $0.isVisible })!
        precondition(store.referenceMenu?.externalPresentation == true && panel.parent === window)
        var menu: WKWebView?
        for _ in 0..<300 {
            for web in panel.contentView.map(webs) ?? [] where (try? await web.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]').length === 2")) as? Bool == true { menu = web }
            if menu != nil { break }; try await Task.sleep(for: .milliseconds(20))
        }
        guard let menu else { throw NSError(domain: "Original child menu did not mount", code: 1) }
        for web in webs(portal) {
            let leaked = try await web.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]').length") as! Int
            precondition(leaked == 0, "Companion menu leaked into the main-window portal")
        }
        let bounds = try await menu.evaluateJavaScript("(()=>{let r=document.querySelector('[role=menu]').getBoundingClientRect();return r.left>=-1&&r.top>=-1&&r.right<=innerWidth+1&&r.bottom<=innerHeight+1})()") as! Bool
        precondition(bounds, "Detached menu clipped its own content")
        try await Task.sleep(for: .milliseconds(450))
        let snapshot: NSImage = try await withCheckedThrowingContinuation { continuation in
            menu.takeSnapshot(with: nil) { image, error in
                if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: error ?? NSError(domain: "Missing menu snapshot", code: 1)) }
            }
        }
        try NSBitmapImageRep(data: snapshot.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "Artifacts/call-flow-20261115/companion-menu.png"))
        _ = try await menu.evaluateJavaScript("document.querySelectorAll('[role=menuitemradio]')[1].click();void 0")
        try await wait("selection and close", { selected == "en" && store.referenceMenu == nil && window.childWindows?.contains(where: { $0.isVisible }) != true })
        precondition(store.nativeMenuDepth == 0 && editor.string == "保留桌宠草稿")
        precondition((trigger as AnyObject).accessibilityPerformPress?() == true)
        try await wait("owner can close its child menu", { store.referenceMenu?.closePresentation != nil })
        store.referenceMenu?.closePresentation?()
        try await wait("owner dismissal cleaned up child", { store.referenceMenu == nil && window.childWindows?.contains(where: { $0.isVisible }) != true })
        precondition(store.nativeMenuDepth == 0 && editor.string == "保留桌宠草稿")
        print("PASS: actual source-window ReferenceMenuButton and retained Claude Menu in child WebKit; checked language selection, unclipped placement, close/depth/draft cleanup and no main-window portal leakage")
    }
}

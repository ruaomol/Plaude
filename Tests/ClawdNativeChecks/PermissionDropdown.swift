import AppKit
import Combine
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

/// Model focus inside the fixture without activating it or showing a test window.
private final class HiddenPermissionFixturePanel: NSPanel {
    override var isKeyWindow: Bool { true }
    override func addChildWindow(_ childWindow: NSWindow, ordered place: NSWindow.OrderingMode) {
        childWindow.alphaValue = 0
        childWindow.ignoresMouseEvents = true
        super.addChildWindow(childWindow, ordered: place)
    }
}

@main struct PermissionDropdownCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "local.plaude.permission-dropdown." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var sent: [String] = []
        let store = AppStore(starting: false, defaults: defaults, permissionReply: { id, option in
            sent.append(id.string + ":" + (option ?? "cancel"))
        })
        store.mode = .duet
        precondition(store.duetInteractiveApprovalPicker && store.displayedPiApprovalMode == .off,
                     "New foreground Duet does not show its actual default")
        store.mode = .chat
        precondition(!store.duetInteractiveApprovalPicker && store.displayedPiApprovalMode == .smart,
                     "Duet default leaked to ordinary Chat")
        store.sessionID = "normal-text-session"
        let prefs = InterfacePreferences(defaults: defaults)
        prefs.interfaceSounds = false
        let options: [JSON] = [
            .object(["optionId": .string("deny-id"), "kind": .string("reject_once")]),
            .object(["optionId": .string("once-id"), "kind": .string("allow_once")]),
            .object(["optionId": .string("repeat-id"), "kind": .string("allow_always"),
                     "name": .string("本轮允许重复运行此命令")])
        ]
        let call: JSON = .object(["kind": .string("execute"), "rawInput": .object(["command": .string("printf fixture")])])
        let request = PermissionRequest(rpcID: .string("normal-request"), params: .object(["toolCall": call, "options": .array(options)]))
        store.permissions = [request]
        let host = NSHostingView(rootView: PermissionCard(request: request)
            .environmentObject(store).environmentObject(prefs)
            .environment(\.locale, Locale(identifier: "zh-CN"))
            .frame(width: 650, height: 220, alignment: .bottom))
        let offscreen = (NSScreen.screens.map { $0.frame.maxX }.max() ?? 0) + 192
        let window = HiddenPermissionFixturePanel(contentRect: CGRect(x: offscreen, y: 0, width: 650, height: 220),
                              styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.ignoresMouseEvents = true
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil); store.shutdown() }
        func views(_ root: NSView?) -> [WKWebView] {
            guard let root else { return [] }
            return ((root as? WKWebView).map { [$0] } ?? []) + root.subviews.flatMap { views($0) }
        }
        func wait(_ name: String, _ predicate: () async -> Bool) async throws {
            for _ in 0..<250 {
                if await predicate() { return }
                try await Task.sleep(for: .milliseconds(20))
            }
            for web in views(host) {
                let state = try? await web.evaluateJavaScript("JSON.stringify({body: document.body.innerHTML.slice(0,4500), buttons:Array.from(document.querySelectorAll('button')).map(b=>[b.textContent,b.getAttribute('aria-haspopup')])})")
                print("DOC", name, state ?? "no JS")
            }
            print("NATIVE", name, window.isKeyWindow, store.referenceMenu?.label as Any, sent)
            for web in views(host) {
                print("EXTRA", (try? await web.evaluateJavaScript("JSON.stringify({result:window.testControl, geometry:document.querySelector('button[aria-haspopup=menu]')?.getBoundingClientRect().toJSON(),text:document.body.innerText})")) ?? "", NSStringFromRect(web.bounds))
            }
            throw RPCError("Timed out: " + name)
        }
        var card: WKWebView?
        try await wait("card") {
            for web in views(host) {
                if (try? await web.evaluateJavaScript("!!document.querySelector('button[aria-haspopup=menu]')")) as? Bool == true {
                    card = web; return true
                }
            }
            return false
        }
        var opened: ReferenceMenuRequest?
        let observation = store.$referenceMenu.sink { if let menu = $0, menu.label == "更多权限选项" { opened = menu } }
        defer { observation.cancel() }
        _ = try await card!.evaluateJavaScript("const own=window.plaudeControlResult;window.plaudeControlResult=(result)=>{window.testControl=result;own(result)};const b=document.querySelector('button[aria-haspopup=menu]');b.dispatchEvent(new PointerEvent('pointerdown',{bubbles:true,cancelable:true,button:0,buttons:1,pointerType:'mouse',isPrimary:true}));b.dispatchEvent(new KeyboardEvent('keydown',{bubbles:true,key:'ArrowDown'}));b.click();void 0")
        var menu: WKWebView?
        try await wait("menu") {
            for panel in NSApp.windows where panel.identifier?.rawValue == "PlaudeReferencePermissionMenu" && panel.isVisible {
                for web in views(panel.contentView) where (try? await web.evaluateJavaScript("!!document.querySelector('[role=menuitem]')")) as? Bool == true {
                    menu = web; return true
                }
            }
            return opened != nil
        }
        precondition(sent.isEmpty, "Opening the menu must not grant approval")
        if let menu { _ = try await menu.evaluateJavaScript("document.querySelector('[role=menuitem]').click();void 0") }
        else if let opened { opened.onSelect?("repeat-id") }
        try await wait("dispatch") { sent == ["normal-request:repeat-id"] && store.permissions.isEmpty }
        print("PASS Standard permission card opens native dropdown; selects exact scoped option once")
    }
}

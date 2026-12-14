import PiKit
import SwiftUI
import WebKit

/// A single local document for the accessory gallery, avoiding one web process
/// per candidate. Only validated appearance choices can cross back to SwiftUI.
struct BotAppearancePicker: NSViewRepresentable {
    @Binding var shape: String
    let resetShape: String
    var enabled = true
    var compact = false
    var isActive: () -> Bool = { true }
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.colorScheme) private var scheme
    @Environment(\.locale) private var locale
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update()
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.disposed = true
        view.configuration.userContentController.removeScriptMessageHandler(forName: "botAppearance")
        view.stopLoading(); view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: BotAppearancePicker
        var disposed = false
        private weak var web: WKWebView?
        private let nonce = UUID().uuidString
        private var ready = false
        private var last = Data()
        init(_ parent: BotAppearancePicker) { self.parent = parent }
        func makeView() -> WKWebView {
            let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
            BotAvatarAssets.install(on: config)
            config.userContentController.add(self, name: "botAppearance")
            let view = WKWebView(frame: .zero, configuration: config); view.setValue(false, forKey: "drawsBackground")
            view.navigationDelegate = self; web = view
            let root = PlaudeEdition.resourceRoot
            let candidates = [Bundle.main.resourceURL?.appendingPathComponent("ChatSurface"), root.appendingPathComponent(".build/ChatSurface")].compactMap { $0 }
            guard let folder = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("bot-appearance.js").path) }),
                  let script = try? String(contentsOf: folder.appendingPathComponent("bot-appearance.js"), encoding: .utf8),
                  let css = try? String(contentsOf: folder.appendingPathComponent("bot-appearance.css"), encoding: .utf8) else { return view }
            view.loadHTMLString("""
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-\(nonce)'; style-src 'unsafe-inline'; connect-src 'none'; img-src plaude-chat:; frame-src 'none'; object-src 'none'; base-uri 'none'"><style>\(css)</style></head><body><div id="root"></div><script nonce="\(nonce)">window.plaudeAppearanceToken='\(nonce)';\(script)</script></body></html>
            """, baseURL: nil)
            return view
        }
        func update() {
            guard ready, !disposed, let web else { return }
            let labels = Dictionary(uniqueKeysWithValues: BotAppearance.shapes.map { ($0.id, InterfaceLanguage.text($0.name)) })
            let payload: [String: Any] = ["shape":parent.shape,"disabled":!parent.enabled || !parent.isActive(),"dark":parent.scheme == .dark,"compact":parent.compact,
                "reduced":parent.reduced || parent.systemReduced,"canReset":parent.shape != parent.resetShape,
                "locale":InterfaceLanguage.current,"labels":labels,"title":InterfaceLanguage.text("更换形象"),"shapeLabel":InterfaceLanguage.text("头像形象"),"resetLabel":InterfaceLanguage.text("重置")]
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: .sortedKeys), data != last, let json = String(data: data, encoding: .utf8) else { return }
            last = data
            web.evaluateJavaScript("window.plaudeBotAppearanceUpdate(\(json))") { _, _ in }
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.webView === web, message.frameInfo.isMainFrame,
                  message.frameInfo.request.url?.absoluteString == "about:blank", let body = message.body as? [String: Any], body["nonce"] as? String == nonce,
                  let action = body["action"] as? String else { return }
            if action == "ready" { ready = true; update(); return }
            guard ready, parent.enabled, parent.isActive() else { return }
            let value = body["value"] as? String ?? ""
            if action == "shape", BotAppearance.shapes.contains(where: { $0.id == value }) {
                if parent.shape != value { ClaudeUIAudio.shared.play(.characterTick) }
                parent.shape = value
            }
            else if action == "reset" {
                if parent.shape != parent.resetShape { ClaudeUIAudio.shared.play(.characterLock) }
                parent.shape = parent.resetShape
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(!disposed && navigationAction.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
}

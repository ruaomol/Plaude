import SwiftUI
import WebKit
import UniformTypeIdentifiers

/// Generated HTML runs in an opaque-origin sandbox, without cookies or native handlers.
/// Only sibling assets inside this artifact's directory are served by the scoped URL scheme.
struct LocalHTMLPreview: NSViewRepresentable {
    let html: String
    let baseURL: URL
    func makeCoordinator() -> Navigation { Navigation() }
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        config.setURLSchemeHandler(context.coordinator, forURLScheme: "plaude-artifact")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        return view
    }
    func updateNSView(_ view: WKWebView, context: Context) {
        guard context.coordinator.html != html || context.coordinator.root != baseURL else { return }
        context.coordinator.html = html
        context.coordinator.root = baseURL.resolvingSymlinksInPath().standardizedFileURL
        let resources = "default-src 'none'; script-src 'unsafe-inline' plaude-artifact:; style-src 'unsafe-inline' plaude-artifact:; img-src data: blob: plaude-artifact:; font-src data: plaude-artifact:; media-src data: blob: plaude-artifact:; connect-src 'none'; form-action 'none'; object-src 'none';"
        let inner = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(resources) frame-src 'none'; base-uri plaude-artifact:\"><base href=\"plaude-artifact://preview/\">" + html
        let escaped = inner.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        view.loadHTMLString("""
        <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta http-equiv="Content-Security-Policy" content="\(resources) frame-src about:; base-uri 'none'">
        <style>html,body,iframe{margin:0;width:100%;height:100%;border:0;overflow:hidden}iframe{display:block}</style></head>
        <body><iframe title="文件预览" sandbox="allow-scripts" srcdoc="\(escaped)"></iframe></body></html>
        """, baseURL: nil)
    }
    final class Navigation: NSObject, WKNavigationDelegate, WKURLSchemeHandler {
        var html: String?
        var root: URL?
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.scheme == "about" ? .allow : .cancel)
        }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let root, let requested = task.request.url, requested.host == "preview" else {
                task.didFailWithError(URLError(.unsupportedURL)); return
            }
            let file = root.appendingPathComponent(requested.path).resolvingSymlinksInPath().standardizedFileURL
            guard file.path.hasPrefix(root.path + "/"),
                  let size = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  size.isRegularFile == true, (size.fileSize ?? .max) <= 20 * 1024 * 1024,
                  let bytes = try? Data(contentsOf: file) else {
                task.didFailWithError(URLError(.noPermissionsToReadFile)); return
            }
            let type = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            let response = HTTPURLResponse(url: requested, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type, "Access-Control-Allow-Origin": "*"])!
            task.didReceive(response); task.didReceive(bytes); task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}

import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Adapts Claudex's local HTML renderer to Piri's per-attachment asset snapshots.
@MainActor
struct PiriLocalHTMLPreview: NSViewRepresentable {
    enum Status: Equatable { case loading, ready, failed }

    let html: String
    let assetsRoot: URL?
    let revision: Int
    @Binding var status: Status

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.setURLSchemeHandler(context.coordinator, forURLScheme: Coordinator.assetScheme)

        let view = WKWebView(frame: .zero, configuration: configuration)
        view.allowsBackForwardNavigationGestures = false
        view.allowsLinkPreview = false
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.load(view, html: html, assetsRoot: assetsRoot, revision: revision, status: $status)
    }

    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.finish()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKURLSchemeHandler {
        fileprivate static let assetScheme = "piri-attachment"
        private static let maximumAssetBytes = 8 * 1024 * 1024

        private struct Page: Equatable {
            let html: String
            let root: URL?
            let revision: Int
        }

        private var page: Page?
        private var navigation: WKNavigation?
        private var assetHost = ""
        private var status: Binding<Status>?
        private var pendingStatus: Status = .loading

        fileprivate func load(_ view: WKWebView, html: String, assetsRoot: URL?, revision: Int, status: Binding<Status>) {
            self.status = status
            let root = assetsRoot?.standardizedFileURL.resolvingSymlinksInPath()
            let next = Page(html: html, root: root, revision: revision)
            guard next != page else { return }

            navigation = nil
            assetHost = UUID().uuidString.lowercased()
            page = next
            view.stopLoading()
            navigation = view.loadHTMLString(Self.document(html, assetHost: assetHost), baseURL: nil)
            publish(navigation == nil ? .failed : .loading)
        }

        fileprivate func finish() {
            page = nil
            navigation = nil
            status = nil
        }

        private func publish(_ status: Status) {
            pendingStatus = status
            // A view update can start navigation. Publish outside SwiftUI's update pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let binding = self.status, binding.wrappedValue != self.pendingStatus else { return }
                binding.wrappedValue = self.pendingStatus
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let url = action.request.url, let frame = action.targetFrame,
                  url.scheme == "about", action.sourceFrame.isMainFrame,
                  action.navigationType == .other else { return .cancel }
            let allowed = frame.isMainFrame ? "about:blank" : "about:srcdoc"
            return url.absoluteString == allowed ? .allow : .cancel
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let navigation, navigation === self.navigation { publish(.ready) }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if let navigation, navigation === self.navigation { publish(.failed) }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if let navigation, navigation === self.navigation { publish(.failed) }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { publish(.failed) }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping (WKPermissionDecision) -> Void) {
            decisionHandler(.deny)
        }

        private static func document(_ html: String, assetHost: String) -> String {
            let scheme = assetScheme
            let resources = [
                "default-src 'none'", "script-src 'unsafe-inline' \(scheme):", "style-src 'unsafe-inline' \(scheme):",
                "img-src data: blob: \(scheme):", "font-src data: \(scheme):", "media-src data: blob: \(scheme):",
                "connect-src 'none'", "worker-src 'none'", "form-action 'none'", "object-src 'none'", "base-uri \(scheme):"
            ].joined(separator: "; ")
            let source = html.replacingOccurrences(of: #"^\uFEFF?\s*<!doctype\s+html\s*>"#, with: "",
                                                   options: [.regularExpression, .caseInsensitive])
            let inner = """
            <!doctype html><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="\(resources); frame-src 'none'">
            <base href="\(scheme)://\(assetHost)/">
            \(source)
            """
            let escaped = inner.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
            return """
            <!doctype html><html><head><meta charset="utf-8">
            <meta name="viewport" content="width=device-width,initial-scale=1">
            <meta http-equiv="Content-Security-Policy" content="\(resources); frame-src about:">
            <style>html,body,iframe{margin:0;width:100%;height:100%;border:0;overflow:hidden}iframe{display:block}</style>
            </head><body><iframe title="网页预览" sandbox="allow-scripts" referrerpolicy="no-referrer" srcdoc="\(escaped)"></iframe></body></html>
            """
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let request = task.request.url, let root = page?.root, let path = assetPath(for: request) else {
                task.didFailWithError(URLError(.unsupportedURL))
                return
            }
            let file = root.appendingPathComponent(path).standardizedFileURL.resolvingSymlinksInPath()
            let fileExtension = file.pathExtension.lowercased()
            guard root.isFileURL, file.path.hasPrefix(root.path + "/"),
                  PiriHTMLAttachmentAssets.fileExtensions.contains(fileExtension),
                  let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  info.isRegularFile == true, (info.fileSize ?? .max) <= Self.maximumAssetBytes,
                  let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count <= Self.maximumAssetBytes else {
                task.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            let mime = switch fileExtension {
            case "js", "mjs": "text/javascript"
            case "css": "text/css"
            default: UTType(filenameExtension: fileExtension)?.preferredMIMEType ?? "application/octet-stream"
            }
            guard let response = HTTPURLResponse(url: request, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": mime, "Access-Control-Allow-Origin": "null", "X-Content-Type-Options": "nosniff"
            ]) else {
                task.didFailWithError(URLError(.cannotParseResponse))
                return
            }
            task.didReceive(response)
            task.didReceive(data)
            task.didFinish()
        }

        private func assetPath(for url: URL) -> String? {
            guard url.scheme == Self.assetScheme, url.host == assetHost,
                  url.user == nil, url.password == nil, url.port == nil,
                  let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath else { return nil }
            var parts = [String]()
            for token in encoded.split(separator: "/", omittingEmptySubsequences: false).dropFirst() {
                guard let part = token.removingPercentEncoding, !part.isEmpty, !part.hasPrefix("."),
                      !part.contains("/"), !part.contains("\\"), !part.contains("\0") else { return nil }
                parts.append(part)
            }
            return parts.isEmpty ? nil : parts.joined(separator: "/")
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}

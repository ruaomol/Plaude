import PiKit
import SwiftUI
import WebKit

/// Bundled CDS controls and original file/progress interaction renderers.
/// The host supplies observed local data and validates every filesystem action.
struct CodePanelWebSurface: NSViewRepresentable {
    @Environment(\.codePanelSizeReporter) private var sizeReporter
    var snapshot: [String: Any]
    var onAction: (String, String) -> Void
    var desktopReference = false
    var modsReference = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduceMotion
    func makeCoordinator() -> Coordinator { Coordinator(desktop: desktopReference, mods: modsReference) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ view: WKWebView, context: Context) {
        var payload = snapshot; payload["dark"] = colorScheme == .dark; payload["reducedMotion"] = reduceMotion
        context.coordinator.onHeight = sizeReporter; context.coordinator.onAction = onAction; context.coordinator.update(payload)
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.dispose()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "workspace")
        view.stopLoading(); view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKURLSchemeHandler, WKNavigationDelegate {
        var onAction: ((String, String) -> Void)?
        var onHeight: ((String, CGFloat) -> Void)?
        var disposed = false
        private weak var view: WKWebView?
        private var ready = false, payload: [String: Any] = [:], last: Data?
        private struct MediaRequest { let ticket: UUID; let work: Task<Void, Never> }
        private var mediaRequests: [ObjectIdentifier: MediaRequest] = [:]
        private var imageTasks:[ObjectIdentifier:Task<Void,Never>] = [:]
        private let mediaLoader: CreativeMediaLoader
        private let creativeLibrary: Result<CreativeLibrary, Error>?
        private let promptLibrary: Result<PromptLibrary, Error>?
        private let url: URL
        private let desktop: Bool
        private let identity = UUID().uuidString
        init(desktop: Bool, mods: Bool = false, creativeLibrary: Result<CreativeLibrary, Error>? = nil, mediaLoader: CreativeMediaLoader = .shared, promptLibrary: Result<PromptLibrary, Error>? = nil) {
            self.desktop = desktop
            self.creativeLibrary = creativeLibrary; self.mediaLoader = mediaLoader
            self.promptLibrary = promptLibrary
            self.url = URL(string: "plaude-chat://surface/" + (mods ? "mods.html":desktop ? "desktop.html":"workspace.html"))!
        }
        func dispose() {
            cancelImages()
            disposed = true; onAction = nil; onHeight = nil
            for request in mediaRequests.values { request.work.cancel() }
            mediaRequests.removeAll()
        }
        private let sourceRoot = PlaudeEdition.resourceRoot
        private func resource(_ name: String) -> URL {
            let bundled = Bundle.main.resourceURL!.appendingPathComponent(name)
            return FileManager.default.fileExists(atPath: bundled.path) ? bundled : sourceRoot.appendingPathComponent(".build/" + name)
        }
        func makeView() -> WKWebView {
            let config = WKWebViewConfiguration(); config.websiteDataStore = ReferenceWebRuntime.dataStore
            config.setURLSchemeHandler(self, forURLScheme: "plaude-chat")
            config.userContentController.add(self, name: "workspace")
            if desktop {
                // Hover previews are muted video; audible playback still
                // requires an explicit action in the detail player's controls.
                config.mediaTypesRequiringUserActionForPlayback = .audio
                let diagnostic = "window.plaudeDesktopErrors=[];const reportPlaudeError=value=>{const text=String(value).slice(0,4000);window.plaudeDesktopErrors.push(text);if(window.plaudeDesktopErrors.length>32)window.plaudeDesktopErrors.shift();window.webkit.messageHandlers.workspace.postMessage({action:'loadError',bridgeIdentity:'\(identity)',value:text})};addEventListener('error',e=>reportPlaudeError(e.message+' '+(e.error?.stack||'')));addEventListener('unhandledrejection',e=>reportPlaudeError(e.reason));"
                config.userContentController.addUserScript(.init(source: diagnostic, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            }
            let web = FileDropWebView(frame: .zero, configuration: config)
            web.setValue(false, forKey: "drawsBackground"); web.navigationDelegate = self
            view = web; web.load(URLRequest(url: url)); return web
        }
        func update(_ snapshot: [String: Any]) { payload = snapshot; if desktop { payload["bridgeIdentity"] = identity }; publish() }
        private func publish() {
            guard ready, !disposed, let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), data != last else { return }
            last = data
            Task { @MainActor [weak self] in
                guard let self, !disposed else { return }
                do { _ = try await view?.callAsyncJavaScript("window.plaudeWorkspaceUpdate(snapshot)", arguments: ["snapshot": payload], in: nil, contentWorld: .page) }
                catch { if !disposed { onAction?("error", error.localizedDescription) } }
            }
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.webView === view, message.frameInfo.isMainFrame, message.frameInfo.request.url == url,
                  let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
            if action == "ready" { ready = true; last = nil; publish() }
            else if desktop, action == "loadError" {
                guard body["bridgeIdentity"] as? String == identity, let value = body["value"] as? String, value.utf8.count < 16001 else { return }
                onAction?("error", value)
            }
            else if desktop {
                guard body["bridgeIdentity"] as? String == identity, body["sessionID"] as? String == payload["sessionID"] as? String,
                      body["scene"] as? String == payload["scene"] as? String,
                      let value = body["value"] as? String, value.utf8.count < 100000 else { return }
                onAction?(action, value)
            }
            else if action == "layout", let height = Double(body["value"] as? String ?? ""), height.isFinite, height > 0, height < 100000 { onHeight?(payload["scene"] as? String ?? "", CGFloat(height)) }
            else { onAction?(action, body["value"] as? String ?? "") }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) { decisionHandler(navigationAction.request.url == url ? .allow : .cancel) }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard !disposed, let request = task.request.url, request.scheme == "plaude-chat" else { task.didFailWithError(URLError(.unsupportedURL)); return }
            if request.host == "integration-icon" { serveIntegrationImage(task); return }
            if request.host == "creative" { serveCreative(task); return }
            if request.host == "prompts" { servePromptPoster(task); return }
            guard ["surface", "reference"].contains(request.host) else { task.didFailWithError(URLError(.unsupportedURL)); return }
            let root = resource(request.host == "surface" ? "ChatSurface" : "ChatReference").standardizedFileURL.resolvingSymlinksInPath()
            let file = root.appendingPathComponent(request.path).standardizedFileURL.resolvingSymlinksInPath()
            let types = ["html": "text/html", "js": "text/javascript", "css": "text/css", "woff2": "font/woff2", "woff": "font/woff", "ttf": "font/ttf", "svg": "image/svg+xml", "png": "image/png"]
            guard file.path.hasPrefix(root.path + "/"), let mime = types[file.pathExtension],
                  request.host != "reference" || !["html", "js"].contains(file.pathExtension),
                  let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true, (values.fileSize ?? .max) < 32 * 1024 * 1024,
                  let bytes = try? Data(contentsOf: file) else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            task.didReceive(HTTPURLResponse(url: request, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Access-Control-Allow-Origin": "*"])!)
            task.didReceive(bytes); task.didFinish()
        }
        private func serveCreative(_ task: WKURLSchemeTask) {
            let request = task.request
            guard desktop, payload["scene"] as? String == "artifacts", let url = request.url,
                  url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                  ["GET", "HEAD"].contains(request.httpMethod ?? "GET"),
                  url.path.hasPrefix("/"), let library = try? (creativeLibrary ?? CreativeLibrary.shared).get() else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            let path = String(url.path.dropFirst())
            let key = ObjectIdentifier(task), ticket = UUID(), loader = mediaLoader
            mediaRequests[key]?.work.cancel()
            let work = Task { @MainActor [weak self, weak task] in
                do {
                    let asset = try await loader.asset(path, library: library)
                    guard let self, let task, !disposed, !Task.isCancelled, mediaRequests[key]?.ticket == ticket else { return }
                    mediaRequests[key] = nil
                    deliverCreative(asset, to: task)
                } catch {
                    guard let self, let task, !disposed, !Task.isCancelled, mediaRequests[key]?.ticket == ticket else { return }
                    mediaRequests[key] = nil
                    task.didFailWithError(URLError(.noPermissionsToReadFile))
                }
            }
            mediaRequests[key] = .init(ticket: ticket, work: work)
        }
        private func deliverCreative(_ asset: CreativeLibrary.Asset, to task: WKURLSchemeTask) {
            let request = task.request, url = request.url!
            var headers = ["Content-Type": asset.mime, "Accept-Ranges": "bytes", "Access-Control-Allow-Origin": "*", "Cache-Control": "private, max-age=31536000, immutable"]
            let rangeHeader = request.value(forHTTPHeaderField: "Range")
            guard let range = CreativeByteRange.parse(rangeHeader, count: asset.bytes.count) else {
                headers["Content-Range"] = "bytes */\(asset.bytes.count)"; headers["Content-Length"] = "0"
                task.didReceive(HTTPURLResponse(url: url, statusCode: 416, httpVersion: "HTTP/1.1", headerFields: headers)!); task.didFinish(); return
            }
            headers["Content-Length"] = String(range.count)
            if rangeHeader != nil { headers["Content-Range"] = "bytes \(range.lowerBound)-\(range.upperBound - 1)/\(asset.bytes.count)" }
            task.didReceive(HTTPURLResponse(url: url, statusCode: rangeHeader == nil ? 200 : 206, httpVersion: "HTTP/1.1", headerFields: headers)!)
            if request.httpMethod != "HEAD" { task.didReceive(asset.bytes.subdata(in: range)) }
            task.didFinish()
        }
        private func servePromptPoster(_ task: WKURLSchemeTask) {
            let request = task.request
            guard desktop, payload["scene"] as? String == "artifacts", let url = request.url,
                  url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
                  ["GET", "HEAD"].contains(request.httpMethod ?? "GET"), url.path.hasPrefix("/"),
                  let library = try? (promptLibrary ?? PromptLibrary.shared).get() else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            let path = String(url.path.dropFirst()), key = ObjectIdentifier(task), ticket = UUID()
            let session = payload["sessionID"] as? String
            mediaRequests[key]?.work.cancel()
            let work = Task { @MainActor [weak self, weak task] in
                do {
                    let asset = try await PromptPosterLoader.shared.asset(path, library: library)
                    guard let self, let task, !disposed, !Task.isCancelled, mediaRequests[key]?.ticket == ticket else { return }
                    mediaRequests[key] = nil
                    guard payload["scene"] as? String == "artifacts", payload["sessionID"] as? String == session else { task.didFailWithError(URLError(.cancelled)); return }
                    deliverCreative(asset, to: task)
                } catch {
                    guard let self, let task, !disposed, !Task.isCancelled, mediaRequests[key]?.ticket == ticket else { return }
                    mediaRequests[key] = nil; task.didFailWithError(URLError(.noPermissionsToReadFile))
                }
            }
            mediaRequests[key] = .init(ticket: ticket, work: work)
        }
        private func serveIntegrationImage(_ task:WKURLSchemeTask) {
            guard desktop,payload["scene"] as? String == "customization",let url=task.request.url,url.query == nil,url.fragment == nil,
                  url.user == nil,url.password == nil,url.port == nil,(task.request.httpMethod ?? "GET") == "GET" else {task.didFailWithError(URLError(.noPermissionsToReadFile));return}
            let key=String(url.path.dropFirst())
            guard key.count==64,key.allSatisfy({$0.isHexDigit}),let source=(payload["integrationIcons"] as? [String:String])?[key],
                  let remote=URL(string:source),IntegrationImageCache.allowed(remote) else {task.didFailWithError(URLError(.noPermissionsToReadFile));return}
            let scope=payload["sessionID"] as? String,handle=ObjectIdentifier(task)
            imageTasks[handle]=Task { @MainActor [weak self] in
                guard let self else {return}
                defer {self.imageTasks[handle]=nil}
                do {
                    let asset=try await IntegrationImageCache.shared.asset(remote)
                    guard !self.disposed,!Task.isCancelled,self.imageTasks[handle] != nil else {return}
                    guard self.payload["sessionID"] as? String == scope,(self.payload["integrationIcons"] as? [String:String])?[key] == source else {
                        task.didFailWithError(URLError(.cancelled));return
                    }
                    task.didReceive(HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":asset.mime,"Cache-Control":"private, max-age=3600"])!)
                    task.didReceive(asset.bytes);task.didFinish()
                } catch {
                    if !self.disposed,!Task.isCancelled,self.imageTasks[handle] != nil {task.didFailWithError(error)}
                }
            }
        }
        func cancelImages() {for task in imageTasks.values {task.cancel()};imageTasks.removeAll()}
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
            imageTasks.removeValue(forKey:ObjectIdentifier(task))?.cancel()
            mediaRequests.removeValue(forKey: ObjectIdentifier(task))?.work.cancel()
        }
    }
}

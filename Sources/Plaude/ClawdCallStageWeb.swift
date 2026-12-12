import AppKit
import PiKit
import SwiftUI
import WebKit

enum ClawdCallOutfit: String, CaseIterable {
    case casual = "shihuku"
    case uniform = "seihuku"

    var title: String { InterfaceLanguage.text(self == .casual ? "私服" : "校服") }
    var identifier: String { self == .casual ? "casual" : "uniform" }
}

struct ClawdCallStageAssets {
    let pageRoot: URL
    let assetRoot: URL

    static let current: Self = {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("CallStage", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent("index.html").path) {
            return Self(pageRoot: bundled, assetRoot: bundled)
        }
        let workspace = PlaudeEdition.resourceRoot
        return Self(pageRoot: workspace.appendingPathComponent("Resources/CallStage", isDirectory: true),
                    assetRoot: workspace.appendingPathComponent("LocalAssets/CallStage", isDirectory: true))
    }()
    static let installed = current.available

    private static let pageFiles = ["index.html", "stage.css", "stage.js"]
    private static let vendorFiles = [
        "vendor/pixi.min.js", "vendor/pixi-unsafe-eval.min.js",
        "vendor/live2dcubismcore.min.js", "vendor/pixi-live2d-display.cubism4.min.js"
    ]
    private static let types = [
        "html": "text/html", "css": "text/css", "js": "text/javascript",
        "json": "application/json", "png": "image/png", "moc3": "application/octet-stream"
    ]
    static let scheme = "plaude-call-stage"
    static let entry = URL(string: "\(scheme)://surface/index.html")!

    var available: Bool {
        ([Self.entry] + Self.vendorFiles.map { Self.entry.deletingLastPathComponent().appendingPathComponent($0) })
            .allSatisfy { resource($0) != nil }
    }

    func supports(role: CompanionCallCharacter, outfit: ClawdCallOutfit) -> Bool {
        let name = role.rawValue
        let model = Self.entry.deletingLastPathComponent()
            .appendingPathComponent("models/\(name)/\(name)_\(outfit.rawValue).model3.json")
        return available && resource(model) != nil
    }

    func resource(_ url: URL) -> (file: URL, mime: String)? {
        guard url.scheme == Self.scheme, url.host == "surface",
              url.port == nil, url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        guard !parts.contains("."), !parts.contains(".."), let name = parts.last else { return nil }
        let relative = parts.joined(separator: "/")
        let root: URL
        if Self.pageFiles.contains(relative) {
            root = pageRoot
        } else if Self.vendorFiles.contains(relative) {
            root = assetRoot
        } else if parts.first == "models", parts.count >= 3, CompanionCallCharacter(rawValue: parts[1]) != nil,
                  ["json", "png", "moc3"].contains((name as NSString).pathExtension) {
            root = assetRoot
        } else { return nil }
        let folder = root.standardizedFileURL.resolvingSymlinksInPath()
        let file = folder.appendingPathComponent(relative).standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(folder.path + "/"), let mime = Self.types[(name as NSString).pathExtension],
              let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true, (values.fileSize ?? .max) < 8 * 1024 * 1024 else { return nil }
        return (file, mime)
    }
}

enum ClawdCallStageFraming: String, Equatable {
    case iphone
    case compact
    case camera
}

struct ClawdCallStageFrame: Equatable {
    let role: CompanionCallCharacter
    let outfit: ClawdCallOutfit
    let speaking: Bool
    let level: Float
    let expression: CompanionExpression
    let reduced: Bool
    var music: Bool = false
    var musicPlaying: Bool = false
    var activity: String = "listening"
    var framing: ClawdCallStageFraming = .iphone
}

enum ClawdCallStageResult: Equatable { case presented, failed }

@MainActor
struct ClawdCallStageWeb: NSViewRepresentable {
    let frame: ClawdCallStageFrame
    let onResult: (ClawdCallStageResult) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ nsView: WKWebView, context: Context) { context.coordinator.update(frame, onResult: onResult) }
    static func dismantleNSView(_ nsView: WKWebView, coordinator: Coordinator) { coordinator.dispose() }

    private final class StageView: WKWebView {
        override var acceptsFirstResponder: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKURLSchemeHandler, WKNavigationDelegate {
        private struct Snapshot: Equatable {
            let frame: ClawdCallStageFrame
            let request: Int
        }

        private let assets: ClawdCallStageAssets
        private weak var view: WKWebView?
        private var ready = false
        private var disposed = false
        private var unavailable = false
        private var snapshot: Snapshot?
        private var sent: Snapshot?
        private var result: ((ClawdCallStageResult) -> Void)?
        private var lastResult: (request: Int, status: ClawdCallStageResult)?
        private var delivery: Task<Void, Never>?
        private var deadline: Task<Void, Never>?
        private var reads: [ObjectIdentifier: Task<Void, Never>] = [:]

        init(assets: ClawdCallStageAssets = .current) { self.assets = assets }

        func makeView() -> WKWebView {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            configuration.setURLSchemeHandler(self, forURLScheme: ClawdCallStageAssets.scheme)
            configuration.userContentController.add(self, name: "callStage")
            let web = StageView(frame: .zero, configuration: configuration)
            web.setValue(false, forKey: "drawsBackground")
            web.navigationDelegate = self
            view = web
            if assets.available { web.load(URLRequest(url: ClawdCallStageAssets.entry)) }
            else { unavailable = true }
            return web
        }

        func update(_ frame: ClawdCallStageFrame, onResult: @escaping (ClawdCallStageResult) -> Void) {
            result = onResult
            let level = frame.speaking && frame.level.isFinite ? (min(1, max(0, frame.level)) * 32).rounded() / 32 : 0
            let normalized = ClawdCallStageFrame(
                role: frame.role,
                outfit: frame.outfit,
                speaking: frame.speaking,
                level: level,
                expression: frame.expression,
                reduced: frame.reduced,
                music: frame.music,
                musicPlaying: frame.musicPlaying,
                activity: frame.activity,
                framing: frame.framing
            )
            let requestChanged = snapshot?.frame.role != frame.role || snapshot?.frame.outfit != frame.outfit
            if requestChanged {
                let next = (snapshot?.request ?? 0) + 1
                snapshot = Snapshot(frame: normalized, request: next)
                deadline?.cancel()
                deadline = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(8)) } catch { return }
                    self?.report(.failed, request: next)
                }
            } else if let request = snapshot?.request {
                snapshot = Snapshot(frame: normalized, request: request)
            }
            if unavailable {
                let request = snapshot?.request
                Task { @MainActor [weak self] in self?.report(.failed, request: request) }
            } else {
                publish()
            }
        }

        private func publish() {
            guard ready, !disposed, !unavailable, delivery == nil, snapshot != sent else { return }
            delivery = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, let snapshot, let view else { return }
                let frame = snapshot.frame
                let payload: [String: Any] = [
                    "role": frame.role.rawValue,
                    "outfit": frame.outfit.rawValue,
                    "speaking": frame.speaking,
                    "level": Double(frame.level),
                    "expression": frame.expression.rawValue,
                    "reduced": frame.reduced,
                    "music": frame.music,
                    "musicPlaying": frame.musicPlaying,
                    "activity": frame.activity,
                    "framing": frame.framing.rawValue,
                    "active": true,
                    "request": snapshot.request
                ]
                sent = snapshot
                do {
                    _ = try await view.callAsyncJavaScript("window.plaudeCallStage.update(state)",
                                                           arguments: ["state": payload], in: nil, contentWorld: .page)
                } catch {
                    report(.failed, request: snapshot.request)
                }
                // The web ticker interpolates the envelope. Keep IPC bounded while native audio streams.
                try? await Task.sleep(for: .milliseconds(28))
                guard !Task.isCancelled else { return }
                delivery = nil
                publish()
            }
        }

        private func report(_ status: ClawdCallStageResult, request: Int?) {
            guard !disposed, let request, request == snapshot?.request else { return }
            if let lastResult, lastResult.request == request {
                guard lastResult.status == .presented, status == .failed else { return }
            }
            lastResult = (request, status)
            deadline?.cancel()
            deadline = nil
            result?(status)
        }

        func dispose() {
            disposed = true
            deadline?.cancel()
            delivery?.cancel()
            for read in reads.values { read.cancel() }
            reads.removeAll()
            result = nil
            view?.configuration.userContentController.removeScriptMessageHandler(forName: "callStage")
            view?.navigationDelegate = nil
            view?.stopLoading()
            view = nil
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.webView === view, message.frameInfo.isMainFrame,
                  message.frameInfo.request.url == ClawdCallStageAssets.entry,
                  let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
            switch type {
            case "ready": ready = true; publish()
            case "presented": report(.presented, request: body["request"] as? Int)
            case "failed":
                if let request = body["request"] as? Int { report(.failed, request: request) }
                else { failPage() }
            default: break
            }
        }

        private func failPage() {
            unavailable = true
            report(.failed, request: snapshot?.request)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { failPage() }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { failPage() }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { failPage() }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            let allowed = navigationAction.targetFrame?.isMainFrame == true && navigationAction.request.url == ClawdCallStageAssets.entry
            decisionHandler(allowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard !disposed, webView === view, let url = task.request.url,
                  (task.request.httpMethod ?? "GET") == "GET", let resource = assets.resource(url) else {
                task.didFailWithError(URLError(.noPermissionsToReadFile))
                return
            }
            let key = ObjectIdentifier(task)
            let work = Task.detached(priority: .userInitiated) { try? Data(contentsOf: resource.file, options: .mappedIfSafe) }
            reads[key] = Task { @MainActor [weak self] in
                let data = await work.value
                guard let self, !disposed, !Task.isCancelled else { return }
                reads[key] = nil
                guard let data,
                      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                        "Content-Type": resource.mime, "Access-Control-Allow-Origin": "*"
                      ]) else {
                    task.didFailWithError(URLError(.cannotOpenFile))
                    return
                }
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            }
        }

        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {
            reads.removeValue(forKey: ObjectIdentifier(task))?.cancel()
        }
    }
}

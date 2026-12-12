import AppKit
import WebKit

// Offscreen snapshot harness for the production chat surface bundle.
// Loads .build/ChatSurface through the same plaude-chat:// scheme the app uses,
// pushes a fixture (JSON file) and writes a PNG. Used to compare rendered tool
// cards against the original desktop reference without a live session.
//
// usage: snapshot-surface <fixture.json> <out.png> [width] [height] [scale] [setup.js]
@MainActor final class Shot: NSObject, WKScriptMessageHandler, WKURLSchemeHandler, WKNavigationDelegate {
    let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    let surfaceRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/ChatSurface")
    let referenceRoot = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".build/ChatReference")
    let fixturePath: String, outPath: String, width: CGFloat, height: CGFloat, scale: CGFloat, setupPath: String?
    var view: WKWebView!
    var window: NSWindow!
    var started = false

    init(fixture: String, out: String, width: CGFloat, height: CGFloat, scale: CGFloat, setup: String?) {
        self.fixturePath = fixture; self.outPath = out; self.width = width; self.height = height; self.scale = scale; self.setupPath = setup
    }

    func start() {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.setURLSchemeHandler(self, forURLScheme: "plaude-chat")
        configuration.userContentController.add(self, name: "chat")
        configuration.userContentController.addUserScript(WKUserScript(source: "window.__errs=[];window.addEventListener('error',e=>(window.__errs).push(String(e.message||e.error)));window.addEventListener('unhandledrejection',e=>(window.__errs).push(String(e.reason)));", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        let frame = NSRect(x: 0, y: 0, width: width, height: height)
        view = WKWebView(frame: frame, configuration: configuration)
        view.navigationDelegate = self
        window = NSWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = view
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        view.load(URLRequest(url: URL(string: "plaude-chat://surface/index.html")!))
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { if !self.started { FileHandle.standardError.write("no renderer ready\n".data(using: .utf8)!); exit(2) } }
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let data = message.body as? [String: Any], let action = data["action"] as? String else { return }
        if action == "ready", !started {
            started = true
            Task { do { try await self.run() } catch { FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!); exit(3) } }
        }
    }

    func fileURL(for url: URL) -> URL? {
        let path = url.path
        switch url.host {
        case "surface": return surfaceRoot.appendingPathComponent(path == "/" ? "index.html" : String(path.dropFirst()))
        case "reference": return referenceRoot.appendingPathComponent(String(path.dropFirst()))
        default: return nil
        }
    }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let file = fileURL(for: url), let data = try? Data(contentsOf: file) else {
            FileHandle.standardError.write("404 \(task.request.url?.absoluteString ?? "-")\n".data(using: .utf8)!)
            task.didFailWithError(NSError(domain: "plaude", code: 404)); return
        }
        let type: String
        switch file.pathExtension {
        case "html": type = "text/html"
        case "js", "mjs": type = "text/javascript"
        case "css": type = "text/css"
        case "woff2": type = "font/woff2"
        case "woff": type = "font/woff"
        case "ttf": type = "font/ttf"
        case "png": type = "image/png"
        case "svg": type = "image/svg+xml"
        case "json": type = "application/json"
        default: type = "application/octet-stream"
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": type, "Access-Control-Allow-Origin": "*"])!
        task.didReceive(response)
        task.didReceive(data); task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        FileHandle.standardError.write("didFinish \(webView.url?.absoluteString ?? "-")\n".data(using: .utf8)!)
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        FileHandle.standardError.write("didFail \(error)\n".data(using: .utf8)!)
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        FileHandle.standardError.write("didFailProvisional \(error)\n".data(using: .utf8)!)
    }

    func js(_ source: String) async throws -> Any? { try await view.evaluateJavaScript(source) }
    func settle(_ milliseconds: UInt64 = 400) async { try? await Task.sleep(nanoseconds: milliseconds * 1_000_000) }

    func run() async throws {
        let fixture = try String(contentsOfFile: fixturePath, encoding: .utf8)
        _ = try await js("window.plaudeUpdate(\(fixture))")
        await settle(900)
        if let setupPath, let setup = try? String(contentsOfFile: setupPath, encoding: .utf8) {
            let setupResult = try await js(setup)
            FileHandle.standardError.write("SETUP: \(String(describing: setupResult))\n".data(using: .utf8)!)
            await settle(UInt64(ProcessInfo.processInfo.environment["PLAUDE_SETTLE_MS"] ?? "800") ?? 800)
        }
        if let probe = try? await js("window.__out") as? String {
            FileHandle.standardError.write("PROBE: \(probe)\n".data(using: .utf8)!)
        }
        if let text = try? await js("document.body.innerText.slice(0,1500)") as? String {
            FileHandle.standardError.write("BODY:\n\(text)\n".data(using: .utf8)!)
        }
        if let html = try? await js("(document.querySelector('.transcript-content')||document.body).innerHTML.slice(0,1200)") as? String {
            FileHandle.standardError.write("HTML:\n\(html)\n".data(using: .utf8)!)
        }
        let image = try await view.takeSnapshot(configuration: nil)
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) else { exit(4) }
        try png.write(to: URL(fileURLWithPath: outPath))
        print("wrote \(outPath) \(rep.pixelsWide)x\(rep.pixelsHigh)")
        exit(0)
    }
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: snapshot-surface <fixture.json> <out.png> [width] [height] [scale] [setup.js]"); exit(1) }
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let shot = Shot(fixture: args[1], out: args[2],
                    width: CGFloat(Double(args.count > 3 ? args[3] : "700") ?? 700),
                    height: CGFloat(Double(args.count > 4 ? args[4] : "900") ?? 900),
                    scale: CGFloat(Double(args.count > 5 ? args[5] : "2") ?? 2),
                    setup: args.count > 6 ? args[6] : nil)
    shot.start()
    app.run()
}

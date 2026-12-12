import SwiftUI
import WebKit
import PiKit

/// A projection of AppStore's existing conversations. No session credentials,
/// filesystem paths or tool dispatch capability enter this WKWebView.
struct ClawdCompanionTranscript: NSViewRepresentable {
    @ObservedObject var store: AppStore
    var session: String?
    var visible = true
    var compact = false
    var compactTurnID: String?
    var onHeight: ((CGFloat) -> Void)?
    var onRead: (() -> Void)?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.plaudeReduceMotion) private var reduced
    var onPreview: (LocalArtifact, [LocalArtifact]) -> Void
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.setPresented(visible)
        guard visible else { return }
        context.coordinator.update(store: store, session: session, dark: colorScheme == .dark, reduced: reduced, compact:compact, compactTurnID:compactTurnID, height:onHeight, read:onRead, preview: onPreview)
    }
    static func compactItems(in items: [TranscriptItem], turnID: String?) -> [TranscriptItem] {
        let bounds: Range<Int>
        if let turnID, !turnID.isEmpty {
            guard let start = items.lastIndex(where: { $0.isDialogueBoundary && $0.id == turnID }) else { return [] }
            let end = items[(start + 1)...].firstIndex(where: \.isDialogueBoundary) ?? items.endIndex
            bounds = (start + 1)..<end
        } else {
            let start = items.lastIndex(where: \.isDialogueBoundary).map { $0 + 1 } ?? items.startIndex
            bounds = start..<items.endIndex
        }
        return items[bounds].filter { item in
            switch item.kind {
            case .assistant: return !item.text.isEmpty || !item.content.isEmpty
            case .tool: return item.toolName == "image_generate"
            default: return false
            }
        }
    }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.disposed = true; coordinator.preview = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "companion"); view.stopLoading(); view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate, WKURLSchemeHandler {
        private let url = URL(string: "plaude-chat://surface/companion.html")!
        private weak var view: WKWebView?
        private var ready = false, sending = false
        var disposed = false
        var preview: ((LocalArtifact, [LocalArtifact]) -> Void)?
        private var session = "", generation = UUID().uuidString
        private var payload: [String: Any] = [:], last: Data?
        private var items: [TranscriptItem] = []
        private var imageBlocks: [String: JSON] = [:]
        private var files: [LocalArtifact] = []
        private var generatedFiles: [String: LocalArtifact] = [:]
        private var imageRatios: [String: Double] = [:]
        private var copyValues: [String: String] = [:]
        private var compact = false
        private var compactTurnID: String?
        private var presented = false
        private var profile = ""
        private var height: ((CGFloat) -> Void)?
        private var read: (() -> Void)?
        private let sourceRoot = PlaudeEdition.resourceRoot
        func setPresented(_ value:Bool) {
            presented=value
            if !value { preview=nil;height=nil;read=nil }
        }
        private func resource(_ name: String) -> URL {
            if let bundled = Bundle.main.resourceURL?.appendingPathComponent(name), FileManager.default.fileExists(atPath: bundled.path) { return bundled }
            return sourceRoot.appendingPathComponent(".build/" + name)
        }
        func makeView() -> WKWebView {
            let config = WKWebViewConfiguration(); config.websiteDataStore = ReferenceWebRuntime.dataStore
            config.setURLSchemeHandler(self, forURLScheme: "plaude-chat"); config.userContentController.add(self, name: "companion")
            let view = WKWebView(frame: .zero, configuration: config); view.setValue(false, forKey: "drawsBackground")
            self.view = view; view.navigationDelegate = self; view.load(URLRequest(url: url)); return view
        }
        func update(store: AppStore, session id: String?, dark: Bool, reduced: Bool, compact:Bool, compactTurnID: String?, height:((CGFloat)->Void)?, read:(()->Void)?, preview: @escaping (LocalArtifact, [LocalArtifact]) -> Void) {
            self.preview = preview
            let id = id ?? ""
            let turnID = compact ? compactTurnID : nil
            if session != id || profile != store.profile || self.compact != compact || self.compactTurnID != turnID {
                session = id;profile=store.profile; generation = UUID().uuidString; last = nil
            }
            self.compact=compact;self.compactTurnID=turnID;self.height=height;self.read=read
            let transcript = store.companionTranscript(id)
            items = compact ? ClawdCompanionTranscript.compactItems(in:transcript,turnID:turnID) : transcript.filter { $0.input["companionEvent"] != .bool(true) }
            let conversation = store.companionConversation(id)
            let workspace = conversation?.workspace ?? ""
            let records = store.imageGenerationRecords(for: id)
            let nativeImages = store.imageGenerationFiles(for: id, workspace: workspace)
            generatedFiles = [:]
            let running = conversation?.running == true && (!compact || turnID == nil || conversation?.turnID == turnID)
            let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .millisecondsSince1970
            var images: [String: JSON] = [:]
            let rows: [[String: Any]] = items.compactMap { item in
                // Attachment bytes have their own generation-scoped resource
                // table. Never encode/decode a 5 MB image on every text delta.
                var projected = item; projected.content = []; projected.input = .null
                guard let data = try? encoder.encode(projected), var row = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
                row["toolName"] = item.toolName; row["label"] = InterfaceLanguage.text(item.friendlyToolName, locale: store.interfaceLocale); row["subject"] = item.toolSubject
                if item.kind == .tool { row["request"] = item.input.pretty; row["detail"] = item.text }
                row["pending"] = item.kind == .tool ? item.isToolPending : running && item.id == items.last?.id
                if item.kind == .tool, item.toolName == "image_generate" {
                    row["request"] = nil; row["detail"] = nil; row["text"] = ""
                    let native = records[item.id] ?? .null
                    let file = nativeImages.first { $0.url.path == native["path"].string }
                    var source = "", ratio = 1.0
                    if let file {
                        generatedFiles[item.id] = file
                        if imageRatios[file.revision] == nil, let image = NSImage(contentsOf: file.url), image.size.height > 0 { imageRatios[file.revision] = Double(image.size.width / image.size.height) }
                        ratio = imageRatios[file.revision] ?? 1
                        var components = URLComponents(); components.scheme = "plaude-chat"; components.host = "companion-generated"; components.path = "/image"
                        components.queryItems = [.init(name: "id", value: item.id), .init(name: "generation", value: generation), .init(name: "revision", value: file.revision)]
                        source = components.url!.absoluteString
                    }
                    row["widget"] = ["type": "image_generation", "status": item.isToolPending ? "running" : item.status == "failed" || native["status"].string == "failed" ? "failed" : file == nil ? "loading" : "completed", "fileID": item.id, "image": source, "ratio": ratio, "error": native["error"].string] as [String: Any]
                }
                var refs: [[String: String]] = []
                for (index, block) in item.content.enumerated() where block["type"].string == "image" {
                    let key = item.id + ":" + String(index)
                    images[key] = block
                    var components = URLComponents(); components.scheme = "plaude-chat"; components.host = "companion-image"; components.path = "/image"
                    components.queryItems = [.init(name: "id", value: key), .init(name: "generation", value: generation)]
                    refs.append(["id": key, "src": components.url!.absoluteString])
                }
                row["images"] = refs
                return row
            }
            files = LocalArtifact.reconcile(conversation?.deliverables ?? [], discovered: nativeImages)
            let revisions = Set(nativeImages.map(\.revision)); imageRatios = imageRatios.filter { revisions.contains($0.key) }
            copyValues = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0.text) })
            let translations: [[String: Any]] = (compact ? []:store.companionTranslations).map { item in
                copyValues[item.id.uuidString + ":source"] = item.source; copyValues[item.id.uuidString + ":translation"] = item.text
                var row:[String:Any] = ["id": item.id.uuidString, "source": item.source, "text": item.text, "running": item.running, "error": item.error.map { InterfaceLanguage.text($0) } ?? ""]
                if let image=item.image {
                    let key=item.id.uuidString+":image";images[key]=image.block
                    var components=URLComponents();components.scheme="plaude-chat";components.host="companion-image";components.path="/image"
                    components.queryItems=[.init(name:"id",value:key),.init(name:"generation",value:generation)]
                    row["images"] = [["id":key,"src":components.url!.absoluteString]]
                }
                return row
            }
            imageBlocks = images
            payload = ["sessionID": id, "generation": generation, "items": rows, "translations": translations, "dark": dark, "reducedMotion": reduced, "locale": store.interfaceLocale,"compact":compact,
                "files": files.map { ["id": $0.id, "name": $0.name, "path": $0.url.path] }]
            payload["usageSamples"] = (store.sessionRecords[id]?.usageSamples ?? []).map { ["timestamp":$0.timestamp,"inputTokens":$0.usage.input,"outputTokens":$0.usage.output] }
            publish()
        }
        private func publish() {
            guard ready, !sending, !disposed, let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), data != last else { return }
            sending = true; last = data
            let snapshot = payload
            Task { @MainActor [weak self] in
                guard let self else { return }
                _ = try? await view?.callAsyncJavaScript("window.plaudeCompanionUpdate(snapshot)", arguments: ["snapshot": snapshot], in: nil, contentWorld: .page)
                sending = false; publish()
            }
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed,message.webView === view,message.frameInfo.isMainFrame, message.frameInfo.request.url == url,
                  let body = message.body as? [String: Any], let action = body["action"] as? String else { return }
            if action == "ready" { ready = true; last = nil; publish(); return }
            guard presented else { return }
            guard body["sessionID"] as? String == session, body["generation"] as? String == generation, let value = body["value"] as? String else { return }
            if action == "height",compact,body["messageID"] as? String == items.last?.id,let value=Double(value),value.isFinite,value>0,value<=20000 { height?(CGFloat(value));return }
            if action == "read",compact,items.contains(where:{$0.id == value}) { read?();return }
            if action == "copyMessage", let text = copyValues[value] { copy(text) }
            if action == "copyText", value.count <= 200000, copyValues.values.contains(where: { $0.contains(value) }) { copy(value) }
            if action == "link", let link = URL(string: value), ["https", "http", "mailto"].contains(link.scheme?.lowercased() ?? ""), items.contains(where: { $0.text.contains(value) || $0.content.contains(where: { $0.pretty.contains(value) }) }) { NSWorkspace.shared.open(link) }
            if action == "file", let file = generatedFiles[value] ?? files.first(where: { $0.id == value }) { preview?(file, files) }
            if action == "saveFile", let file = generatedFiles[value] { file.saveCopy() }
            if action == "previewImage", let block = imageBlocks[value], let data = Data(base64Encoded: block["data"].string), data.count <= 5 * 1024 * 1024 {
                let mime = block["mimeType"].string
                guard let ext = ["image/png": "png", "image/jpeg": "jpg", "image/webp": "webp", "image/gif": "gif"][mime] else { return }
                let folder = PiRuntime.root.appendingPathComponent("Attachments/Preview", isDirectory: true)
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appendingPathComponent(UUID().uuidString + "." + ext)
                    try data.write(to: file, options: .atomic)
                    if let artifact = LocalArtifact(url: file) { preview?(artifact, [artifact]) }
                } catch { return }
            }
        }
        private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) { decisionHandler(action.request.url == url ? .allow : .cancel) }
        func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
            guard let request = task.request.url, request.scheme == "plaude-chat" else { task.didFailWithError(URLError(.unsupportedURL)); return }
            if request.host == "companion-generated" {
                let query = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard presented, query.first(where: { $0.name == "generation" })?.value == generation,
                      let id = query.first(where: { $0.name == "id" })?.value, let file = generatedFiles[id],
                      query.first(where: { $0.name == "revision" })?.value == file.revision,
                      let current = LocalArtifact(url: file.url), current.revision == file.revision,
                      file.byteCount < 25 * 1024 * 1024, let data = try? Data(contentsOf: file.url) else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
                let mime = ["png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "webp": "image/webp"][file.fileExtension] ?? "application/octet-stream"
                finish(task, url: request, mime: mime, bytes: data); return
            }
            if request.host == "companion-image" {
                let query = URLComponents(url: request, resolvingAgainstBaseURL: false)?.queryItems ?? []
                guard query.first(where: { $0.name == "generation" })?.value == generation,
                      let id = query.first(where: { $0.name == "id" })?.value, let block = imageBlocks[id],
                      ["image/png", "image/jpeg", "image/gif", "image/webp"].contains(block["mimeType"].string),
                      let data = Data(base64Encoded: block["data"].string), data.count <= 5 * 1024 * 1024 else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
                finish(task, url: request, mime: block["mimeType"].string, bytes: data); return
            }
            guard ["surface", "reference"].contains(request.host) else { task.didFailWithError(URLError(.unsupportedURL)); return }
            let root = resource(request.host == "surface" ? "ChatSurface" : "ChatReference").standardizedFileURL.resolvingSymlinksInPath()
            let file = root.appendingPathComponent(request.path).standardizedFileURL.resolvingSymlinksInPath()
            let types = ["html": "text/html", "js": "text/javascript", "mjs": "text/javascript", "css": "text/css", "woff2": "font/woff2", "woff": "font/woff", "ttf": "font/ttf", "svg": "image/svg+xml"]
            let lazy = (try? Data(contentsOf: resource("ChatReference").appendingPathComponent("lazy-modules.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] } ?? []
            let permitted = request.host == "surface" ? ["companion.html", "companion.js", "companion.css", "chat.css"].contains(String(request.path.dropFirst())) : !["html", "js", "mjs"].contains(file.pathExtension) || lazy.contains(file.lastPathComponent)
            guard permitted, file.path.hasPrefix(root.path + "/"), let mime = types[file.pathExtension],
                  let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), info.isRegularFile == true, (info.fileSize ?? .max) <= 32 * 1024 * 1024,
                  let data = try? Data(contentsOf: file) else { task.didFailWithError(URLError(.noPermissionsToReadFile)); return }
            finish(task, url: request, mime: mime, bytes: data)
        }
        private func finish(_ task: WKURLSchemeTask, url: URL, mime: String, bytes: Data) {
            task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": mime, "Access-Control-Allow-Origin": "*"])!); task.didReceive(bytes); task.didFinish()
        }
        func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    }
}

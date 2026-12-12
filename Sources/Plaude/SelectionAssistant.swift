import AppKit
import WebKit
import PiKit

/// An ephemeral, tool-free model call. It never creates a chat session or
/// changes the active turn; closing the card terminates the actual request.
@MainActor final class SelectionAssistant {
    private var query: Task<Void, Never>?
    private var requestID = "", selectedText = "", question = "", answer = ""
    private var history: [[String:String]] = []
    private var sequence = 0, finished = false
    private var pendingDelivery: Task<Void, Never>?
    private weak var webView: WKWebView?
    private var terminationObserver: NSObjectProtocol?

    init() {
        terminationObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }
    deinit {
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        query?.cancel()
    }
    func cancel(id: String? = nil) {
        guard id == nil || id == requestID else { return }
        query?.cancel(); pendingDelivery?.cancel(); pendingDelivery = nil
        query = nil; requestID = ""; answer = ""; history = []; finished = false
    }

    func handle(_ body: [String:Any], store: AppStore, webView: WKWebView) {
        guard let action = body["action"] as? String else { return }
        if action == "selectionCancel" { cancel(id: body["requestID"] as? String); return }
        guard let id = body["requestID"] as? String, !id.isEmpty, id.count <= 150 else { return }
        if action == "selectionContinue" {
            guard id == requestID, finished, !answer.isEmpty else { return }
            let exchanges = history + [["role":"user", "content":question], ["role":"assistant", "content":answer]]
            let discussion = ([selectedText] + exchanges.map { $0["content"] ?? "" }).joined(separator: "\n\n")
            quoteResult(store.addComposerQuote(discussion, source: "选文问答"), id: id, in: webView)
            return
        }
        guard let text = body["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.count <= 16000,
              let turnID = body["turnID"] as? String,
              let turn = ConversationTurn.group(store.transcript.items).first(where: { $0.id == turnID }) else {
            reject(id: id, in: webView); return
        }
        let user = body["sourceRole"] as? String == "user"
        if action == "selectionQuote" {
            quoteResult(store.addComposerQuote(text, source: user ? "你的消息" : "助手回复"), id: id, in: webView)
            return
        }
        guard action == "selectionAsk", let question = body["question"] as? String,
              !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.count <= 4000 else { reject(id: id, in: webView); return }
        let source = user ? turn.user?.text ?? "" : turn.items.filter { $0.kind == .assistant || $0.kind == .thought }.map(\.text).joined(separator: "\n\n")
        let context: String
        if let range = source.range(of: text) {
            let start = source.index(range.lowerBound, offsetBy: -2000, limitedBy: source.startIndex) ?? source.startIndex
            let end = source.index(range.upperBound, offsetBy: 2000, limitedBy: source.endIndex) ?? source.endIndex
            context = String(source[start..<end].prefix(12000))
        } else { context = String(source.prefix(8000)) }
        let history = body["history"] as? [[String:String]] ?? []
        guard history.count <= 8, history.reduce(0, { $0 + ($1["content"]?.count ?? 0) }) <= 24000 else { reject(id: id, in: webView); return }
        start(id: id, text: text, question: question, context: context, history: history, model: store.currentModelID, view: webView)
    }
    private func reject(id: String, in view: WKWebView) {
        Task { _ = try? await view.callAsyncJavaScript("window.plaudeSelectionUpdate?.(event);", arguments: ["event":["requestID":id, "sequence":1, "state":"error", "text":"", "error":"source_changed"]], in: nil, contentWorld: .page) }
    }

    private func quoteResult(_ success: Bool, id: String, in view: WKWebView) {
        Task { _ = try? await view.callAsyncJavaScript("window.plaudeSelectionQuoteResult?.(result);", arguments: ["result":["requestID":id, "success":success]], in: nil, contentWorld: .page) }
    }
    private func start(id: String, text: String, question: String, context: String, history: [[String:String]], model: String, view: WKWebView) {
        cancel(); requestID = id; selectedText = text; self.question = question; self.history = history; webView = view; sequence = 0
        query = Task { [weak self] in
            do {
                try await ACPClient.query(reference: context + "\n\nSelection:\n" + text, question: question, history: history, model: model) { [weak self] value in
                    guard let self, self.requestID == id, !self.finished else { return }
                    self.answer = value
                    guard self.pendingDelivery == nil else { return }
                    self.pendingDelivery = Task { [weak self] in
                        await Task.yield()
                        guard let self, !Task.isCancelled, self.requestID == id, !self.finished else { return }
                        self.pendingDelivery = nil; self.deliver("stream")
                    }
                }
                guard !Task.isCancelled, self?.requestID == id else { return }
                self?.deliver("done")
            } catch {
                guard !Task.isCancelled, self?.requestID == id else { return }
                self?.deliver("error", error: "model_unavailable")
            }
        }
    }
    private func deliver(_ state: String, error: String? = nil) {
        guard !requestID.isEmpty, !finished else { return }
        if state != "stream" { finished = true; pendingDelivery?.cancel(); pendingDelivery = nil }
        sequence += 1
        var event: [String:Any] = ["requestID":requestID, "sequence":sequence, "state":state, "text":answer]
        if let error { event["error"] = error }
        guard let webView else { return }
        Task { _ = try? await webView.callAsyncJavaScript("window.plaudeSelectionUpdate?.(event);", arguments: ["event":event], in: nil, contentWorld: .page) }
    }
}

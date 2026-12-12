import SwiftUI
import WebKit
import PiKit

struct BotInspectorLibraryPane: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editing: BotInspectorEditingState
    let bot: BotCoworker
    @ViewState private var height: CGFloat = 330
    var body: some View {
        BotInspectorLibrarySurface(bot: bot, onHeight: { if abs(height - $0) > 0.5 { height = $0 } })
            .frame(height: height).accessibilityIdentifier("bot.inspector.library")
    }
}

struct BotInspectorEditorPresentation: ViewModifier {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editing: BotInspectorEditingState
    func body(content: Content) -> some View {
        content.sheet(item: $editing.editor) { transaction in
            BotInspectorFieldEditor(editing: editing, transaction: transaction).environmentObject(store)
        }
    }
}

private struct BotInspectorLibrarySurface: NSViewRepresentable {
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.plaudeReduceMotion) private var reduced
    let bot: BotCoworker
    var onHeight: (CGFloat) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> WKWebView { context.coordinator.makeView() }
    func updateNSView(_ view: WKWebView, context: Context) { context.coordinator.parent = self; context.coordinator.update() }
    static func dismantleNSView(_ view: WKWebView, coordinator: Coordinator) {
        coordinator.disposed = true; view.stopLoading(); view.configuration.userContentController.removeScriptMessageHandler(forName: "botInspector"); view.navigationDelegate = nil
    }
    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        var parent: BotInspectorLibrarySurface
        var disposed = false
        private weak var web: WKWebView?
        private let document = UUID().uuidString
        private var ready = false, last = Data()
        init(_ parent: BotInspectorLibrarySurface) { self.parent = parent }
        func makeView() -> WKWebView {
            let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .nonPersistent(); configuration.userContentController.add(self, name: "botInspector")
            let view = WKWebView(frame: .zero, configuration: configuration); view.setValue(false, forKey: "drawsBackground"); view.navigationDelegate = self; web = view
            let root = PlaudeEdition.resourceRoot
            let folders = [Bundle.main.resourceURL?.appendingPathComponent("ChatSurface"), root.appendingPathComponent(".build/ChatSurface")].compactMap { $0 }
            guard let folder = folders.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("bot-inspector.js").path) }),
                  let script = try? String(contentsOf: folder.appendingPathComponent("bot-inspector.js"), encoding: .utf8),
                  let css = try? String(contentsOf: folder.appendingPathComponent("bot-inspector.css"), encoding: .utf8) else { return view }
            view.loadHTMLString("""
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-\(document)'; style-src 'unsafe-inline'; font-src data:; connect-src 'none'; img-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'"><style>\(css)</style></head><body><div id="root"></div><script nonce="\(document)">window.plaudeInspectorDocument='\(document)';\(script)</script></body></html>
            """, baseURL: nil)
            return view
        }
        func update() {
            guard ready, !disposed, let web else { return }
            let store = parent.store, bot = parent.bot
            let memory = store.botMemoryOwnerID == bot.id ? store.botMemoryDraft : ""
            let payload: [String: Any] = ["owner": store.profile, "botID": bot.id, "revision": bot.revision,
                "role": bot.role, "instructions": bot.instructions, "memory": memory, "memoryLoading": store.botMemoryLoading,
                "memoryReady": store.botMemoryOwnerID == bot.id && !store.botMemory.isNull,
                "piModel": bot.piModel,
                "locale": store.interfaceLocale, "dark": parent.scheme == .dark, "reduced": parent.reduced]
            guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), data != last else { return }; last = data
            web.evaluateJavaScript("window.plaudeInspectorUpdate?.(" + String(decoding: data, as: UTF8.self) + ")", completionHandler: nil)
        }
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard !disposed, message.webView === web, message.frameInfo.isMainFrame, message.frameInfo.request.url?.absoluteString == "about:blank",
                  let body = message.body as? [String: Any], body["documentID"] as? String == document, let action = body["action"] as? String else { return }
            if action == "ready" { ready = true; last = Data(); update(); return }
            let store = parent.store, bot = parent.bot
            guard body["owner"] as? String == store.profile, body["botID"] as? String == bot.id,
                  body["revision"] as? String == bot.revision, store.botInspectedCoworker?.id == bot.id, store.botInspectorVisible, store.botInspectorSection == "library" else { return }
            if action == "height", let value = body["height"] as? Double, value.isFinite, (40...2400).contains(value) { parent.onHeight(value); return }
            guard store.mode == .bot, store.page == .conversation, web?.window?.isVisible == true, web?.visibleRect.isEmpty == false,
                  store.botCoworkers.first(where: { $0.id == bot.id })?.revision == bot.revision else { return }
            if action == "artifacts" {
                if store.activeBot?.id==bot.id { store.page = .artifacts }
                else {
                    // This is an explicit gallery navigation, unlike opening
                    // member details. Select its real owner before opening the
                    // existing gallery; openBot parks the original room draft.
                    let owner=store.profile,presentation=store.botInspectorPresentationID
                    Task {
                        guard store.profile==owner,store.botInspectorPresentationID==presentation,store.botInspectedCoworker?.id==bot.id else { return }
                        await store.openBot(bot.id)
                        guard store.profile==owner,store.activeBot?.id==bot.id else { return }
                        store.page = .artifacts
                    }
                }
            }
            else if action == "memory", store.botMemoryOwnerID != bot.id || store.botMemory.isNull { Task { await store.loadBotMemory(bot, refresh: true) } }
            else if let field = BotInspectorEditingState.Field(rawValue: action) { store.openBotInspectorField(field, bot: bot) }
        }
        func webView(_ view: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) { decisionHandler(!disposed && action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel) }
    }
}

struct BotInspectorFieldEditor: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var editing: BotInspectorEditingState
    let transaction: BotInspectorEditingState.Editor
    private var active: Bool { editing.editor?.id == transaction.id && store.profile == transaction.owner && store.botInspectedCoworker?.id == transaction.botID && store.botInspectorVisible }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(InterfaceLanguage.text(transaction.field.title)).font(Theme.sans(15, weight: .medium))
                Spacer()
                IconButton(icon: "X", label: "关闭") { if active { editing.editor = nil } }.disabled(editing.editorSaving)
            }
            let fieldValue = Binding(get: { active ? editing.editorText : "" }, set: { if active { editing.editorText = $0 } })
            if transaction.field == .piModel {
                BotInspectorModelChoices(selection: fieldValue, botID: transaction.botID)
                    .disabled(!active || editing.editorSaving)
            } else {
                TextEditor(text: fieldValue)
                    .font(Theme.sans(13)).scrollContentBackground(.hidden).padding(10).frame(height: transaction.field == .role ? 100 : 240)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.border, lineWidth: 0.5))
                    .disabled(!active || editing.editorSaving).accessibilityLabel(InterfaceLanguage.text(transaction.field.title))
            }
            if let error = editing.editorError { Text(error).font(Theme.sans(11)).foregroundStyle(Theme.clay).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button { if active { editing.editor = nil } } label: { Text("取消").padding(.horizontal, 12).padding(.vertical, 7) }.buttonStyle(ReferenceButtonStyle()).keyboardShortcut(.cancelAction).disabled(editing.editorSaving)
                Button { Task { if editing.editorError != nil { await store.retryBotInspectorField() } else { await store.saveBotInspectorField() } } } label: { Text(InterfaceLanguage.text(editing.editorError == nil ? "保存" : "重试")).padding(.horizontal, 12).padding(.vertical, 7) }.buttonStyle(ReferenceButtonStyle(kind: .brand)).foregroundStyle(.white).keyboardShortcut(.defaultAction).disabled(!active || !editing.editorDirty || editing.editorSaving)
            }.font(Theme.sans(12))
        }.padding(18).frame(width: 390).background(Theme.canvas).foregroundStyle(Theme.text)
            .interactiveDismissDisabled(editing.editorSaving)
    }
}

private struct BotInspectorModelChoices: View {
    @EnvironmentObject private var store: AppStore
    @Binding var selection: String
    let botID: String
    @ViewState private var models: [ModelChoice] = []
    @ViewState private var loadError: String?
    @ViewState private var loading = true
    @ViewState private var attempt = 0
    @ViewState private var query = ""

    private var filtered: [ModelChoice] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return models }
        return models.filter { ($0.name + " " + $0.id).localizedCaseInsensitiveContains(term) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            modelRow(.init(id: "", name: InterfaceLanguage.text("跟随对话模型", locale: store.interfaceLocale)))
            Divider()
            if loading {
                ProviderLoadingView(kind: .pi, label: "正在读取可用模型…", size: 20)
                    .frame(maxWidth: .infinity, minHeight: 48)
            } else if let loadError {
                HStack {
                    Text(loadError).textSelection(.enabled)
                    Spacer()
                    Button { attempt += 1 } label: { Text(InterfaceLanguage.text("重试", locale: store.interfaceLocale)) }
                        .buttonStyle(ReferenceButtonStyle())
                }.font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(8)
            } else {
                if models.count > 6 {
                    TextField(InterfaceLanguage.text("搜索模型", locale: store.interfaceLocale), text: $query)
                        .textFieldStyle(.roundedBorder).padding(.horizontal, 8)
                }
                if filtered.isEmpty {
                    Text(InterfaceLanguage.text("未找到匹配模型", locale: store.interfaceLocale))
                        .font(Theme.sans(12)).foregroundStyle(Theme.quiet).padding(8)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 1) {
                            ForEach(filtered) { modelRow($0) }
                        }
                    }.frame(height: min(230, CGFloat(filtered.count) * 46))
                }
            }
        }
        .task(id: attempt) {
            loading = true; loadError = nil
            defer { loading = false }
            do { models = try await store.loadBotModelCatalog(botID: botID) }
            catch is CancellationError { return }
            catch { loadError = error.localizedDescription }
        }
    }

    private func modelRow(_ model: ModelChoice) -> some View {
        ModelOption(model: model, selected: selection == model.id, detail: !model.id.isEmpty, compact: true, focused: false) {
            selection = model.id
        }
        .accessibilityIdentifier("bot.inspector.model." + (model.id.isEmpty ? "follow" : model.id))
    }
}

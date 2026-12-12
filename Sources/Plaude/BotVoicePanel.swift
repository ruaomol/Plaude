import SwiftUI
import AppKit
import WebKit
import PiKit

/// One in-app island under the Bot's identity pill. Audio stays alive when
/// captions fold, and the original Grok document/figure are retained.
struct BotCallIslandView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject var call: BotVoiceController
    let width: CGFloat
    @ViewState private var height: CGFloat = 64
    @Environment(\.plaudeReduceMotion) private var reduced
    var body: some View {
        BotVoiceSurface(call: call, onHeight: { if abs(height - $0) > 0.5 { height = $0 } })
            .frame(width: width, height: height)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: height > 90 ? 28 : 34))
            .overlay(RoundedRectangle(cornerRadius: height > 90 ? 28 : 34).stroke(Theme.border.opacity(0.8), lineWidth: 0.5))
            .clipShape(RoundedRectangle(cornerRadius: height > 90 ? 28 : 34))
            .shadow(color: .black.opacity(0.08), radius: 15, x: 0, y: 6)
            // Grok's retained grid tray owns the expansion curve. Native
            // geometry follows those measured frames without a second spring.
            .accessibilityIdentifier("bot.call.island")
    }
}

/// Verified local outputs from this colleague's real transcript. Empty state
/// stays small, and opening an artifact uses the existing native preview.
struct BotVoiceResults: View {
    @EnvironmentObject private var store: AppStore
    let bot: BotCoworker
    private var files: [LocalArtifact] { Array(LocalArtifact.discover(in: store.companionTranscript(bot.sessionID), workspace: bot.workspace).suffix(6).reversed()) }
    var body: some View {
        if !files.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("输出内容").font(Theme.sans(11, weight: .medium)).foregroundStyle(Theme.quiet)
                ForEach(files) { file in
                    Button { store.presentAttachment(file) } label: {
                        HStack(spacing: 7) {
                            CDSIcon(symbol: "File", size: 15)
                            Text(file.name).font(Theme.sans(12)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                            CDSIcon(symbol: "ArrowUpRight", size: 11)
                        }.padding(.vertical, 5)
                    }.buttonStyle(ReferenceButtonStyle(radius: 6))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct BotVoiceSurface: NSViewRepresentable {
    @EnvironmentObject private var store: AppStore
    @Environment(\.plaudeReduceMotion) private var reduced
    @Environment(\.accessibilityReduceMotion) private var systemReduced
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var call: BotVoiceController
    var onHeight: (CGFloat) -> Void
    func makeCoordinator() -> Coordinator { call.surface }
    func makeNSView(context: Context) -> NSView {
        let coordinator = context.coordinator
        coordinator.bind(store: store, call: call, onHeight: onHeight)
        let slot = BotVoiceSlot(); slot.changed = { [weak coordinator] in coordinator?.visibilityChanged() }; coordinator.attach(slot); return slot
    }
    func updateNSView(_ slot: NSView, context: Context) {
        let coordinator = context.coordinator
        coordinator.bind(store: store, call: call, onHeight: onHeight)
        coordinator.attach(slot)
        coordinator.update(reduced: reduced || systemReduced, dark: scheme == .dark)
    }
    static func dismantleNSView(_ slot: NSView, coordinator: Coordinator) {
        coordinator.detach(slot)
    }
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        private(set) var web: WKWebView?
        private weak var slot: NSView?
        private weak var store: AppStore?
        private weak var call: BotVoiceController?
        private var onHeight: ((CGFloat) -> Void)?
        private var documentID = UUID().uuidString
        private var ready = false
        var valid = true
        private var payload: [String: Any] = [:]
        private var encoded = Data()
        func attach(_ slot: NSView) {
            if web == nil {
                let config = WKWebViewConfiguration(); config.websiteDataStore = .nonPersistent()
                BotAvatarAssets.install(on: config)
                let port = BotVoiceMessagePort(); port.owner = self
                config.userContentController.add(port, name: "botVoice")
                let view = WKWebView(frame: .zero, configuration: config)
                view.navigationDelegate = self; view.setValue(false, forKey: "drawsBackground"); view.autoresizingMask = [.width, .height]
                web = view; load()
            }
            self.slot = slot
            if let web, web.superview !== slot { web.removeFromSuperview(); slot.addSubview(web); web.frame = slot.bounds }
        }
        func detach(_ slot: NSView) {
            if self.slot === slot { self.slot = nil; onHeight = nil; web?.removeFromSuperview(); visibilityChanged() }
        }
        func visibilityChanged() {
            let paused = slot?.window?.occlusionState.contains(.visible) != true || slot?.visibleRect.isEmpty != false
            if payload["paused"] as? Bool != paused { payload["paused"] = paused; flush() }
        }
        func bind(store: AppStore, call: BotVoiceController, onHeight: @escaping (CGFloat) -> Void) {
            self.store = store; self.call = call; self.onHeight = onHeight
        }
        func load() {
            guard let web else { return }; ready = false; encoded = Data(); documentID = UUID().uuidString
            let root = PlaudeEdition.resourceRoot
            let candidates = [Bundle.main.resourceURL?.appendingPathComponent("ChatSurface"), root.appendingPathComponent(".build/ChatSurface")].compactMap { $0 }
            guard let folder = candidates.first(where: { FileManager.default.fileExists(atPath: $0.appendingPathComponent("bot-voice.js").path) }),
                  let script = try? String(contentsOf: folder.appendingPathComponent("bot-voice.js"), encoding: .utf8),
                  let css = try? String(contentsOf: folder.appendingPathComponent("bot-voice.css"), encoding: .utf8) else { return }
            let nonce = UUID().uuidString
            web.loadHTMLString("""
            <!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src 'none';script-src 'nonce-\(nonce)';style-src 'unsafe-inline';font-src data:;img-src plaude-chat:;connect-src 'none';frame-src 'none';object-src 'none';base-uri 'none'"><style>\(css)</style></head><body><div id="root"></div><script nonce="\(nonce)">window.plaudeBotVoiceDocument='\(documentID)';\(script)</script></body></html>
            """, baseURL: nil)
        }
        func update(reduced: Bool, dark: Bool) {
            guard valid, let store, let call else { return }
            let seconds = Int(max(0, (call.endedAt ?? .now).timeIntervalSince(call.startedAt ?? .now)))
            payload = ["profile": call.owner, "lifetime": call.lifetime, "target": call.target.key,
                "name": call.name, "status": call.phase == .ended ? "idle" : call.phase.rawValue, "inputRevision": call.inputRevision,
                "muted": call.muted, "speakerMuted": call.speakerMuted, "speaking": call.speaking, "working": call.working,
                "avatarState": call.avatarState, "receiving": call.receiving, "transcribing": call.transcribing, "caption": call.caption, "userCaption": call.userCaption,
                "speakerID": call.speakerID, "captionSpeakerID": call.captionSpeakerID,
                "groupCall": call.groupCall, "avatarSpeakerID": call.avatarSpeakerID,
                "turns": call.visibleTranscript(),
                "inputLevel": call.inputLevel, "outputLevel": call.outputLevel,
                "startedAt": call.startedAt.map { $0.timeIntervalSince1970 * 1000 } as Any? ?? NSNull(),
                "duration": String(format: "%d:%02d", seconds / 60, seconds % 60),
                "members": call.members.map { member in ["id": member.id, "name": member.name, "shape": member.avatarShape, "color": member.avatarColor, "state": store.botAvatarState(member)] },
                "pending": call.pending.map { ["id": $0.id, "text": $0.text] },
                "error": call.error.map { InterfaceLanguage.text($0, locale: store.interfaceLocale) } ?? "", "reduced": reduced, "dark": dark, "locale": store.interfaceLocale,
                "paused": slot?.window?.occlusionState.contains(.visible) != true || slot?.visibleRect.isEmpty != false]
            flush()
        }
        private func flush() {
            guard valid, ready, let web, !payload.isEmpty, let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]), data != encoded else { return }
            encoded = data
            web.evaluateJavaScript("window.plaudeBotVoiceUpdate?.(" + String(decoding: data, as: UTF8.self) + ")", completionHandler: nil)
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard valid, message.frameInfo.isMainFrame, message.frameInfo.request.url?.absoluteString == "about:blank",
                  let body = message.body as? [String: Any], body["documentID"] as? String == documentID,
                  let store, let call, store.botVoice === call, store.profile == call.owner else { return }
            let action = body["action"] as? String ?? ""
            if action == "ready" { ready = true; encoded = Data(); flush(); return }
            guard body["profile"] as? String == call.owner, body["lifetime"] as? String == call.lifetime,
                  body["target"] as? String == call.target.key else { return }
            if action == "height", let height = body["height"] as? Double, height.isFinite, (40...1200).contains(height) { onHeight?(height); return }
            guard store.mode == .bot, store.page == .conversation, call.active,
                  slot?.window?.isVisible == true, slot?.visibleRect.isEmpty == false else { return }
            guard call.active else { return }
            switch action {
            case "display": if let revision = body["revision"] as? UInt64 { call.displayed(revision: revision) }
            case "settings": openSettings(body, store: store, call: call)
            case "mic": call.toggleMute()
            case "speaker": call.toggleSpeaker()
            case "end": call.end()
            case "stopPlayback": call.interruptPlayback()
            case "retry": call.retry()
            case "open": Task { await store.revealBotVoice() }
            case "discard": if let id = body["inputID"] as? String { call.discard(id) }
            case "member": if let id = body["memberID"] as? String, call.members.contains(where: { $0.id == id }) { store.showBotConversationPreview(id) }
            default: break
            }
        }
        private func openSettings(_ body: [String: Any], store: AppStore, call: BotVoiceController) {
            guard let web, let window = web.window, let raw = body["anchor"] as? [String: Double],
                  let x = raw["x"], let y = raw["y"], let width = raw["width"], let height = raw["height"],
                  [x,y,width,height].allSatisfy(\.isFinite), width > 0, height > 0,
                  NSRect(x: 0, y: 0, width: web.bounds.width, height: web.bounds.height).contains(NSRect(x: x, y: y, width: width, height: height)) else { return }
            let anchor = NSRect(x: x, y: web.isFlipped ? y : web.bounds.height - y - height, width: width, height: height)
            let request = ReferenceMenuRequest(kind: "custom", screenAnchor: window.convertToScreen(web.convert(anchor, to: nil)), rowID: "bot-call:" + call.lifetime, sourceView: web, returnResponder: window.firstResponder)
            request.items = [.init(id: "speaker", title: call.speakerMuted ? "打开通话声音" : "关闭通话声音", symbol: "Speaker", checked: call.speakerMuted),
                             .init(id: "chat", title: "打开通话对话", symbol: "Chat")]
            if call.error != nil { request.items.append(.init(id: "retry", title: "重试", symbol: "ArrowClockwise")) }
            request.minimumWidth = 180
            request.onSelect = { [weak store, weak call] action in
                guard let store, let call, store.botVoice === call, call.active else { return }
                if action == "speaker" { call.toggleSpeaker() }
                else if action == "chat" { Task { await store.revealBotVoice() } }
                else if action == "retry" { call.retry() }
            }
            store.referenceMenu = request; store.nativeMenuDepth += 1
        }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { load() }
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.targetFrame?.isMainFrame == true && action.request.url?.absoluteString == "about:blank" ? .allow : .cancel)
        }
    }
}

private final class BotVoiceSlot: NSView {
    var changed: (() -> Void)?
    override func layout() { super.layout(); subviews.first?.frame = bounds; changed?() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); changed?() }
}
private final class BotVoiceMessagePort: NSObject, WKScriptMessageHandler {
    weak var owner: BotVoiceSurface.Coordinator?
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        owner?.userContentController(userContentController, didReceive: message)
    }
}

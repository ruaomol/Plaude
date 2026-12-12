import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotPrivateExchangeCheck {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        app.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }

    @MainActor static func run() async throws {
        let suite = "plaude.bot-exchange." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        let preferences = InterfacePreferences(defaults: defaults)
        preferences.motion = "reduced"
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "Artifacts/bot-private-exchange-20261118")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let delivery = String(repeating: "a", count: 32)
        let people: [JSON] = [("a", "墨白", "fedora"), ("b", "青岚", "cat")].map { id, name, shape in
            .object(["id": .string(id), "name": .string(name), "sessionID": .string("session-" + id),
                     "revision": .string("1"), "workspace": .string("/tmp"), "avatarShape": .string(shape)])
        }
        let reply = "已经核对，可以继续实现。"
        let request = "请核对这份交付清单。"
        var readCount = 0
        store.botTransport = { fields in
            if fields["action"] == .string("list") {
                return .object(["bots": .array(people), "rooms": .array([]), "tasks": .array([]), "links": .array([.object([
                    "id": .string(delivery), "kind": .string("message"), "status": .string("settled"),
                    "sourceID": .string("a"), "targetID": .string("b"), "hasReply": .bool(true),
                    "updatedAt": .number(Date.now.timeIntervalSince1970)
                ])])])
            }
            guard fields["action"] == .string("private_exchange"), fields["delivery_id"] == .string(delivery),
                  fields["source_id"] == .string("a"), fields["peer_id"] == .string("b"),
                  fields["source_session_id"] == .string("session-a"), fields["peer_session_id"] == .string("session-b") else {
                throw RPCError("Wrong native exchange coordinates")
            }
            readCount += 1
            return .object(["deliveryID": .string(delivery), "sourceID": .string("a"), "peerID": .string("b"),
                "sourceSessionID": .string("session-a"), "peerSessionID": .string("session-b"),
                "sourceRevision": .string("1"), "peerRevision": .string("1"), "status": .string("settled"),
                "entries": .array([(request, "a", "message"), (reply, "b", "reply")].enumerated().map { index, entry in
                    .object(["id": .string("entry:" + entry.2), "speakerID": .string(entry.1), "text": .string(entry.0),
                             "atMs": .number(Date.now.timeIntervalSince1970 * 1000 - Double(120 - index * 30) * 1000),
                             "deliveryID": .string(delivery)])
                })])
        }
        store.isConnected = true; store.mode = .bot; store.page = .conversation
        await store.refreshBotTeam()
        store.sessionID = "session-a"; store.sessionTitle = "墨白"; store.draft = "留在底层的草稿"
        store.transcript.user("跟青岚确认交付清单。")
        var item = TranscriptItem(id: "exchange-tool", kind: .tool, title: "message_agent", status: "completed", input: .object(["target": .string("b")]))
        item.botToolReceipt = .object(["tool": .string("message_agent"), "action": .string("message"),
                                       "status": .string("queued"), "deliveryID": .string(delivery)])
        store.transcript.items.append(item)
        store.transcript.items.append(.init(kind: .assistant, text: "已联系青岚。"))

        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(preferences).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: CGRect(x: 24, y: 65, width: 950, height: 640),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        func attributes(_ object: Any, key: String) -> [String] {
            guard let node = object as? NSObject else { return [] }
            func value(_ name: String) -> Any? { node.responds(to: NSSelectorFromString(name)) ? node.value(forKey: name) : nil }
            return [value(key) as? String].compactMap { $0 } + ((value("accessibilityChildren") as? [Any]) ?? []).flatMap { attributes($0, key: key) }
        }
        func wait(_ name: String, until condition: () async -> Bool) async throws {
            for _ in 0..<240 {
                if await condition() { return }
                try await Task.sleep(for: .milliseconds(30))
            }
            throw RPCError("Timeout: " + name)
        }
        func chat() -> WKWebView? { views(host).compactMap { $0 as? WKWebView }.first { $0.url?.lastPathComponent == "bot-chat.html" } }
        func assertJS(_ script: String) async -> Bool {
            (try? await chat()?.evaluateJavaScript(script)) as? Bool == true
        }

        try await wait("exact sent receipt") { await assertJS("document.querySelector('[data-bot-exchange-event=exchange-tool][data-bot-exchange-phase=replied] button[data-bot-exchange-open]')!==null") }
        let outgoingWebView = chat()
        let before = try await outgoingWebView?.evaluateJavaScript("document.scrollingElement.scrollTop") as? Double
        _ = try await outgoingWebView?.evaluateJavaScript("document.querySelector('[data-bot-exchange-open]').click();true")
        try await wait("native texts in the dedicated workspace") {
            store.botPrivateExchangeSelection?.entries.map(\.text) == [request, reply] &&
            attributes(host, key: "accessibilityIdentifier").contains("bot.exchange.close") &&
            views(host).contains(where: { ($0 as? WKWebView)?.url?.lastPathComponent == "sidebar.html" })
        }
        guard store.sessionID == "session-a", store.draft == "留在底层的草稿", readCount == 1 else {
            throw RPCError("Opening exchange moved the main session, draft or transport")
        }
        let sidebar = views(host).compactMap { $0 as? WKWebView }.first { $0.url?.lastPathComponent == "sidebar.html" }
        let sidebarAvailable = try await sidebar?.evaluateJavaScript("!!document.querySelector('button[data-agent-id]:not(:disabled)') || !!document.querySelector('[data-agent-id] button:not(:disabled)')") as? Bool
        guard sidebarAvailable == true else { throw RPCError("Private exchange blocked the navigation sidebar") }
        try await Task.sleep(for: .milliseconds(260))
        host.layoutSubtreeIfNeeded()
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("private-exchange-workspace.png"))
        }
        store.closeBotPrivateExchange()
        try await wait("focus returns to the original receipt") { await assertJS("document.activeElement?.hasAttribute('data-bot-exchange-open')===true") }
        let after = try await outgoingWebView?.evaluateJavaScript("document.scrollingElement.scrollTop") as? Double
        guard chat() === outgoingWebView, before == after, store.draft == "留在底层的草稿" else { throw RPCError("Close changed main reading position or draft") }

        store.sessionID = "session-b"; store.sessionTitle = "青岚"; store.transcript = Transcript()
        let incoming: JSON = .object(["sessionUpdate": .string("user_message_chunk"), "messageId": .string(UUID().uuidString),
            "content": .object(["type": .string("text"), "text": .string(request)]),
            "_meta": .object(["plaude": .object(["botIncomingDelivery": .object(["deliveryID": .string(delivery), "senderID": .string("a")])])])])
        store.transcript.apply(incoming); store.transcript.apply(incoming)
        store.transcript.items.append(.init(kind: .assistant, text: reply))
        try await wait("native receipt shown once on recipient") { await assertJS("document.querySelectorAll('.bot-incoming-lane button[data-bot-exchange-open][data-bot-id=a]').length===1") }
        _ = try await chat()?.evaluateJavaScript("document.querySelector('.bot-incoming-lane button[data-bot-exchange-open]').click();true")
        try await wait("recipient opens the same pair and original delivery") {
            store.botPrivateExchangeSelection?.entries.map(\.text) == [request, reply] && readCount == 2
        }
        guard store.sessionID == "session-b", store.botPrivateExchangeSelection?.viewerID == "b" else {
            throw RPCError("Incoming receipt moved or used the wrong participant's perspective")
        }
        store.page = .botTeam
        guard store.botPrivateExchangeSelection == nil else { throw RPCError("Changing workspace left an old exchange active") }
        print("PASS: outgoing and incoming exact private receipt, full detail workspace, both bodies, deduplication, retained underlying document, scroll, draft and focus")
    }
}

import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct BotMainInteractionChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("Artifacts/bot-main-mode")
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.bot-main." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        defaults.set("left", forKey: "botCollaborationIslandDock")
        let index = output.appendingPathComponent(suite + ".json"), file = output.appendingPathComponent(suite + ".txt")
        try Data("owned attachment".utf8).write(to: file)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index); try? FileManager.default.removeItem(at: file) }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ message: String, _ condition: () async throws -> Bool) async throws {
            for _ in 0..<240 { if (try? await condition()) == true { return }; try await Task.sleep(for: .milliseconds(25)) }
            throw RPCError("Timed out: " + message)
        }
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        try require(defaults.object(forKey: "botCollaborationIslandDock") == nil, "Retired Bot collaboration dock was left in preferences")
        store.botTransport = { _ in .object(["bots": .array(["a", "b"].map { id in .object(["id": .string("fixture-" + id), "name": .string("同事 " + id), "role": .string("验收"), "sessionID": .string("fixture-session-" + id), "workspace": .string(output.path), "revision": .string(id)]) }), "rooms": .array([]), "tasks": .array([]), "activity": .array([])]) }
        store.isConnected = true; await store.refreshBotTeam()
        let attachment = Attachment(url: file, block: .object(["type": .string("resource_link"), "uri": .string(file.absoluteString), "name": .string(file.lastPathComponent)]))
        for id in ["a", "b"] {
            store.newConversation(.bot); store.sessionID = "fixture-session-" + id
            store.transcript.user(id == "a" ? "A 独立历史" : "B 独立历史")
            store.draft = id == "a" ? "A 草稿" : "B 草稿"
            store.attachments = id == "a" ? [attachment] : []
        }
        store.newConversation(.bot); store.botInspectorVisible = false
        try require(!store.clawdConversations().contains { $0.mode == .bot }, "Small C retained a desktop Bot conversation entry")
        for bot in store.activeCoworkers {
            let actions = store.botMenuItems(bot.id)
            try require(!actions.contains { $0.id == "desktop" } && actions.contains { $0.id == "pin" }, "Retired desktop action remains or ordinary pinning was removed")
        }
        let prefs = InterfacePreferences(defaults: defaults); prefs.desktopClawdEnabled = false; prefs.clawdSounds = false; prefs.clawdVoice = false
        let host = NSHostingView(rootView: RootView().environmentObject(store).environmentObject(prefs).defaultAppStorage(defaults))
        let window = NSWindow(contentRect: .init(x: 40, y: 40, width: 1060, height: 720), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host
        let foreground = NSWorkspace.shared.frontmostApplication
        defer { window.orderOut(nil); store.shutdown(); if NSWorkspace.shared.frontmostApplication?.processIdentifier == ProcessInfo.processInfo.processIdentifier { foreground?.activate(options: []) } }
        window.makeKeyAndOrderFront(nil)
        await store.openBot("fixture-a"); await store.openBot("fixture-b")
        try await wait("only current Bot gets the composer") { (window.firstResponder as? ComposerTextView)?.string == "B 草稿" }
        try require(store.sessionID == "fixture-session-b" && store.attachments.isEmpty, "Fast switch retained the wrong owner's files")
        let editor = window.firstResponder as! ComposerTextView
        editor.setSelectedRange(NSRange(location: (editor.string as NSString).length, length: 0)); editor.insertText("，继续", replacementRange: NSRange(location: NSNotFound, length: 0))
        try await wait("native input updates B") { store.draft == "B 草稿，继续" }
        await store.openBot("fixture-a")
        try await wait("A input and attachment restored") { (window.firstResponder as? ComposerTextView)?.string == "A 草稿" && store.attachments.first?.id == attachment.id }
        await store.openBot("fixture-b")
        try await wait("B input kept") { (window.firstResponder as? ComposerTextView)?.string == "B 草稿，继续" }
        store.botPeekID = "fixture-a"
        var reader: WKWebView?
        try await wait("real colleague preview") {
            for web in views(host).compactMap({ $0 as? WKWebView }) {
                if (try? await web.evaluateJavaScript("document.body.innerText.includes('A 独立历史')")) as? Bool == true { reader = web; return true }
            }; return false
        }
        window.makeFirstResponder(reader!)
        store.composerFocusRevision += 1
        try await Task.sleep(for: .milliseconds(200))
        try require(!(window.firstResponder is ComposerTextView), "Late main composer callback stole colleague-preview focus")
        try require(store.sessionID == "fixture-session-b" && store.draft == "B 草稿，继续", "Preview changed the active conversation or draft")
        store.botPeekID = nil; await store.openBot("fixture-b")
        try await wait("closing preview returns to current input") { (window.firstResponder as? ComposerTextView)?.string == "B 草稿，继续" }
        try await wait("preview finishes leaving the main interface") { !(reader?.isDescendant(of: host) ?? false) }
        try require(!NSApp.windows.contains { $0.identifier?.rawValue.hasPrefix("PlaudeBotPet.") == true }, "Bot created a desktop window")
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap); try bitmap.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent("main-bot.png"))
        }
        let report: [String: Any] = ["passed": true, "scope": "Real RootView, native composer and WebKit preview; controlled cached Bot conversations", "desktopEntryRemoved": true, "noDesktopWindows": true, "ordinaryPinningPreserved": true, "rapidSwitchKeepsCurrentFocus": true, "perBotDraftAndAttachment": true, "previewDoesNotStealInput": true, "nativeTextInput": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("main-interaction.json"))
        print("PASS: Main Bot switching, drafts/attachments, native text input, preview focus ownership and removed desktop entry")
    }
}

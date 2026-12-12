import AppKit
import SwiftUI
import WebKit
import PiKit
@testable import Plaude

@main struct ArtifactFlowChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fatalError("Artifact flow: \(error)") }
        }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let output = root.appendingPathComponent("Artifacts/artifact-mode-isolation-20261115")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let folder = fm.temporaryDirectory.appendingPathComponent("artifact-flow-" + UUID().uuidString)
        let code = folder.appendingPathComponent("project"), botFolder = folder.appendingPathComponent("bot")
        try fm.createDirectory(at: code, withIntermediateDirectories: true)
        try fm.createDirectory(at: botFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let suite = "artifact-flow-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"))
        defer { store.shutdown() }
        let library = try CreativeLibrary(root: root.appendingPathComponent(".build/ChatSurface/creative"))
        let entry = library.catalog.entries.first!, owner = store.profile
        func request(_ id: String = UUID().uuidString) -> String { String(data: try! JSONSerialization.data(withJSONObject: ["id": entry.id, "revision": library.catalog.revision, "requestID": id]), encoding: .utf8)! }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wait(_ label: String, _ condition: () -> Bool) async throws {
            for _ in 0..<250 { if condition() { return }; try await Task.sleep(for: .milliseconds(30)) }
            throw RPCError("Timeout: " + label)
        }
        let attachment = folder.appendingPathComponent("brief.txt")
        try "A retained attachment".write(to: attachment, atomically: true, encoding: .utf8)
        store.newConversation(.code); store.sessionID = "code-task"; store.workspace = code.path
        store.draft = "Keep the current project brief"; store.attachments = [try Attachment.read(attachment)]
        _ = store.addComposerQuote("Code-only reference", source: "fixture")
        store.isConnected = true; store.selectPlanning(); store.codeUseWorktree = true; store.codeAdditionalFolders = [folder.path]
        store.isRunning = true; store.page = .artifacts
        let codeScope = store.artifactGalleryContext!
        try require(store.useCreativeTemplate(request(), profile: owner, library: library, context: codeScope), "Busy Code could not prepare a draft")
        try require(store.mode == .code && store.sessionID == "code-task" && store.workspace == code.path && store.isRunning, "Creative selection changed Code execution identity")
        try require(store.draft.hasSuffix("Keep the current project brief") && store.attachments.count == 1 && store.composerQuotes.first?.text == "Code-only reference", "Creative selection overwrote composer data")
        try require(store.planning && store.codeUseWorktree && store.codeAdditionalFolders == [folder.path], "Creative selection discarded Code settings")
        store.isRunning = false
        store.page = .artifacts; let stale = store.artifactGalleryContext!
        store.page = .conversation; store.page = .artifacts
        let unchanged = store.draft
        try require(!store.useCreativeTemplate(request(), profile: owner, library: library, context: stale) && store.draft == unchanged, "Old gallery visit changed a new composer")
        store.page = .conversation; store.newConversation(.chat); store.sessionID = "chat-owner"; store.draft = "Chat brief"
        try require(store.composerQuotes.isEmpty, "Code quote leaked into Chat")
        store.page = .artifacts
        try require(store.prepareArtifactDraft("Create a document", profile: owner) && store.mode == .chat && store.sessionID == "chat-owner" && store.draft.hasSuffix("Chat brief"), "Chat did not keep its original composer")
        store.draft = ""
        store.client.onQuestion?(.number(4901), .object(["sessionId": .string("chat-owner"), "mode": .string("form"), "message": .string("Choose format"), "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "enum": .array([.string("A"), .string("B")])])])])]))
        store.page = .artifacts
        try require(!store.prepareArtifactDraft("Must not become an RPC answer", profile: owner) && store.draft.isEmpty && !store.questions.isEmpty, "Artifact prompt replaced a pending native question answer")
        store.questions = []; store.page = .conversation
        store.newConversation(.code); _ = store.addComposerQuote("Old home quote", source: "fixture")
        store.newConversation(.chat)
        try require(store.composerQuotes.isEmpty, "Sessionless modes shared a pending quote")
        var botRevision = "b1", roomRevision = "r1", nativeMutations = 0
        let nativeFile = botFolder.appendingPathComponent("same-name.md"), otherFile = code.appendingPathComponent("same-name.md")
        try "Bot deliverable".write(to: nativeFile, atomically: true, encoding: .utf8)
        try "Code deliverable".write(to: otherFile, atomically: true, encoding: .utf8)
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "room_snapshot": return .object([:])
            case "artifacts": return .object(["artifacts": .array([.object(["path": .string(nativeFile.path)]), .object(["path": .string(otherFile.path)])])])
            case "list":
                return .object(["bots": .array([.object(["id": .string("bot-a"), "name": .string("Owned Bot"), "sessionID": .string("bot-chat"), "workspace": .string(botFolder.path), "revision": .string(botRevision)])]),
                    "rooms": .array([.object(["id": .string("room-a"), "name": .string("Room A"), "memberIDs": .array([.string("bot-a")]), "revision": .string(roomRevision)]), .object(["id": .string("room-b"), "name": .string("Room B"), "memberIDs": .array([.string("bot-a")]), "revision": .string("r1")])])])
            default: nativeMutations += 1; throw RPCError("Selection must not submit or create a Bot")
            }
        }
        store.isConnected = true; await store.refreshBotTeam(); store.newConversation(.bot); store.prepareBotHome()
        store.botSetup.goal = "Bot home brief"; store.botSetup.files = [try Attachment.read(attachment)]
        store.page = .artifacts
        try require(store.prepareArtifactDraft("Make this", profile: owner) && store.mode == .bot && store.page == .botHome && store.botSetup.goal.hasSuffix("Bot home brief") && store.botSetup.files.count == 1, "Bot Home used the wrong composer")
        store.selectBotHomeRecipient(.coworker("bot-a"), revision: botRevision); store.page = .artifacts
        let selectedHome = store.artifactGalleryContext!; botRevision = "b1-avatar-change"; await store.refreshBotTeam()
        try require(!store.prepareArtifactDraft("stale home target", profile: owner, context: selectedHome) && store.artifactDraftAvailable, "Home recipient revision did not retire old callbacks and admit a fresh visit")
        try require(store.prepareArtifactDraft("Selected Bot brief", profile: owner) && store.botHomeTarget == .coworker("bot-a") && store.page == .botHome, "Home selection changed the intended recipient")
        store.openBotRoom("room-a"); store.draft = "Room A brief"; _ = store.addComposerQuote("Room A reference", source: "fixture")
        store.page = .artifacts
        try require(store.useCreativeTemplate(request(), profile: owner, library: library) && store.botRoomID == "room-a" && store.draft.hasSuffix("Room A brief") && store.mode == .bot, "Template escaped its original room")
        store.openBotRoom("room-b"); try require(store.composerQuotes.isEmpty, "Room A quote leaked into Room B")
        store.openBotRoom("room-a"); try require(store.composerQuotes.first?.text == "Room A reference", "Room A lost its quote")
        store.page = .artifacts; let oldRoom = store.artifactGalleryContext!; roomRevision = "r2"; await store.refreshBotTeam()
        try require(!store.prepareArtifactDraft("stale room", profile: owner, context: oldRoom), "Changed room acquired an old template")
        store.newConversation(.bot); store.sessionID = "bot-chat"; store.workspace = botFolder.path; store.draft = "Bot-specific brief"; store.page = .artifacts
        await store.refreshArtifactLibrary()
        try require(store.artifactLibrary.contains { $0.id == nativeFile.path } && !store.artifactLibrary.contains { $0.id == otherFile.path }, "Native Bot output discovery escaped its workspace")
        try require(store.useCreativeTemplate(request(), profile: owner, library: library) && store.sessionID == "bot-chat" && store.mode == .bot && store.draft.hasSuffix("Bot-specific brief"), "Template changed the selected Bot")
        store.page = .artifacts; let oldBot = store.artifactGalleryContext!; botRevision = "b2"; await store.refreshBotTeam()
        try require(!store.prepareArtifactDraft("stale bot", profile: owner, context: oldBot), "Changed Bot acquired an old template")
        try require(nativeMutations == 0, "Choosing a template performed a backend mutation")
        let file = LocalArtifact(url: nativeFile)!, identity = ArtifactFileIdentity(file)!
        let replacement = botFolder.appendingPathComponent("replacement")
        try "replacement bytes".write(to: replacement, atomically: true, encoding: .utf8)
        try fm.removeItem(at: nativeFile); try fm.moveItem(at: replacement, to: nativeFile)
        try require(ArtifactFileIdentity(file) != identity, "A replaced file kept destructive confirmation identity")

        // Production ACP routing discovers an offscreen delivery without
        // navigating to it or replacing the visible file preview.
        var deferred: CheckedContinuation<JSON, Error>?
        let transport = ClawdSessionTransport(request: { method, _, _ in
            if method == "session/new" { return .object(["sessionId": .string("background-code")]) }
            if method == "session/prompt" { return try await withCheckedThrowingContinuation { deferred = $0 } }
            throw RPCError("Unexpected native route: " + method)
        }, notify: { _, _ in }, bridge: { _, _, _ in .object([:]) })
        let background = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("background-index.json"), companionTransport: transport)
        background.isConnected = true; background.sessionID = "visible-chat"; background.draft = "Visible draft"; background.previewFile = LocalArtifact(url: attachment)
        let delivered = code.appendingPathComponent("background-result.md")
        try "Actual background output".write(to: delivered, atomically: true, encoding: .utf8)
        let sid = try await background.submitFromCompanion("A background task", session: "__draft__", expectedMode: .code, workspace: code.path)
        try await wait("background native prompt", { deferred != nil })
        background.client.onUpdate?(sid, .object(["sessionUpdate": .string("tool_call"), "toolCallId": .string("native-write"), "title": .string("write_file"), "status": .string("in_progress"), "rawInput": .object(["path": .string(delivered.path)])]))
        background.client.onUpdate?(sid, .object(["sessionUpdate": .string("tool_call_update"), "toolCallId": .string("native-write"), "status": .string("completed")]))
        try require(background.artifactLibrary.contains { $0.id == delivered.path }, "Hidden Code tool completion did not publish its actual file")
        try require(background.sessionID == "visible-chat" && background.draft == "Visible draft" && background.previewFile?.id == attachment.path, "Background discovery changed the visible composer/preview")
        deferred?.resume(returning: .object(["stopReason": .string("end_turn")])); deferred = nil
        try await wait("background settled", { background.companionConversation(sid)?.running == false })
        background.shutdown()

        // Actual renderer -> native action -> the same Code composer.
        store.newConversation(.code); store.sessionID = "ui-code-owner"; store.workspace = code.path; store.draft = "Visible Code brief"; store.page = .artifacts
        let host = NSHostingView(rootView: ArtifactsLibraryView().environmentObject(store))
        let window = NSWindow(contentRect: .init(x: 0, y: 0, width: 1050, height: 780), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false; window.contentView = host; window.orderOut(nil)
        func web(_ view: NSView) -> WKWebView? { (view as? WKWebView) ?? view.subviews.compactMap(web).first }
        var surface: WKWebView?
        for _ in 0..<300 { if let w = web(host), (try? await w.evaluateJavaScript("[...document.querySelectorAll('[role=tab]')].some(e=>e.textContent.includes('动态灵感'))")) as? Bool == true { surface = w; break }; try await Task.sleep(for: .milliseconds(30)) }
        guard let surface else { throw RPCError("Native gallery did not mount") }
        _ = try await surface.evaluateJavaScript("[...document.querySelectorAll('[role=tab]')].find(e=>e.textContent.includes('动态灵感')).click();void 0")
        for _ in 0..<200 { if (try? await surface.evaluateJavaScript("!!document.querySelector('[data-gallery-card] [data-primary]')")) as? Bool == true { break }; try await Task.sleep(for: .milliseconds(30)) }
        _ = try await surface.evaluateJavaScript("document.querySelector('[data-gallery-card] [data-primary]').click();void 0")
        for _ in 0..<200 { if (try? await surface.evaluateJavaScript("!!document.querySelector('[role=dialog] video')")) as? Bool == true { break }; try await Task.sleep(for: .milliseconds(30)) }
        _ = try await surface.evaluateJavaScript("[...document.querySelectorAll('[role=dialog] button')].find(e=>e.textContent.trim()==='以此创作').click();void 0")
        try await wait("renderer Code draft", { store.page == .conversation })
        try require(store.mode == .code && store.sessionID == "ui-code-owner" && store.workspace == code.path && store.draft.hasSuffix("Visible Code brief"), "Actual Make this action routed to Chat")
        let errors = try await surface.evaluateJavaScript("window.plaudeDesktopErrors") as? [String] ?? []
        try require(errors.isEmpty, "Renderer errors: \(errors)")
        window.orderOut(nil)
        let result: [String: Any] = ["actualWebKit": true, "codeSameSessionAndProject": true, "chatSameComposer": true, "botSameProfile": true, "roomSameTarget": true, "botHomeDraftAndAttachments": true, "lateGalleryAndRevisionRejected": true, "quotesIsolated": true, "nativeBotOutputBoundary": true, "replacedFileIdentityRejected": true, "nativeMutations": nativeMutations]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("flow-verification.json"))
        print("PASS: native Code/Chat/Bot/room/Home target and draft ownership, old gallery/revision refusal, quote isolation, Bot native outputs, file replacement guard and real WebKit Make this -> original Code composer")
    }
}

import AppKit
import SwiftUI
import PiKit
@testable import Plaude

@main struct ArtifactDraftReplacementChecks {
    @MainActor static func main() {
        setbuf(stdout, nil)
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fatalError("Artifact draft replacement: \(error)") }
        }
        NSApp.run()
    }
    @MainActor static func run() async throws {
        let fm = FileManager.default, root = URL(fileURLWithPath: fm.currentDirectoryPath)
        let folder = fm.temporaryDirectory.appendingPathComponent("artifact-replacement-" + UUID().uuidString)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let suite = "artifact-replacement-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("index.json"),
            sessionLibraryTransport: .init(delete: { _ in }, exists: { _ in false }, list: { _ in .object(["sessions": .array([])]) }))
        defer { store.shutdown() }
        let images = try PromptLibrary.shared.get(), motion = try CreativeLibrary.shared.get()
        let imageA = images.catalog.entries[0], imageB = images.catalog.entries[1]
        let motionA = motion.catalog.entries[0], motionB = motion.catalog.entries[1]
        let file = folder.appendingPathComponent("human-reference.txt")
        try "An attachment owned by the human".write(to: file, atomically: true, encoding: .utf8)
        let attachment = try Attachment.read(file)
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        func wire(_ id: String, _ revision: String, token: String = UUID().uuidString) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: ["id": id, "revision": revision, "requestID": token]), encoding: .utf8)!
        }
        @discardableResult func image(_ entry: PromptLibrary.Entry, request: String? = nil) -> Bool {
            store.page = .artifacts
            return store.useImagePrompt(request ?? wire(entry.id, images.catalog.revision), profile: store.profile, library: images)
        }
        @discardableResult func effect(_ entry: CreativeLibrary.Entry) -> Bool {
            store.page = .artifacts
            return store.useCreativeTemplate(wire(entry.id, motion.catalog.revision), profile: store.profile, library: motion)
        }
        func enter(_ mode: WorkspaceMode, _ id: String, base: String) {
            store.newConversation(mode); store.sessionID = id; store.workspace = folder.path
            store.transcript.user("Local fixture history for " + id)
            store.draft = base; store.attachments = [attachment]
            _ = store.addComposerQuote("Human quote for " + id, source: "fixture")
        }
        func retained(_ base: String, _ id: String, mode: WorkspaceMode) throws {
            try require(store.mode == mode && store.sessionID == id && store.draft.contains(base), "Selection changed composer identity or human text: " + id)
            try require(store.attachments.map(\.id) == [attachment.id] && store.composerQuotes.first?.text == "Human quote for " + id, "Selection discarded human files/quotes: " + id)
        }
        var nativeTextEdits = 0
        func nativeReplaceAll(_ authored: String, home: Bool = false) throws {
            let before = home ? store.botSetup.goal : store.draft
            let expectedRange = NSRange(location: 0, length: before.utf16.count)
            var receivedRange: NSRange?
            let binding = Binding<String>(get: { home ? store.botSetup.goal : store.draft }, set: { if home { store.botSetup.goal = $0 } else { store.draft = $0 } })
            let composer = NativeComposer(text: binding, height: .constant(70), enabled: true,
                onTextEdit: { previous, updated, range in
                    nativeTextEdits += 1; receivedRange = range
                    if home { store.applyBotHomeComposerEdit(before: previous, after: updated, range: range) }
                    else { store.applyComposerEdit(before: previous, after: updated, range: range) }
                }, onSubmit: {})
            let coordinator = composer.makeCoordinator(), editor = ComposerTextView(frame: .init(x: 0, y: 0, width: 640, height: 100))
            editor.isRichText = false; editor.isEditable = true; editor.delegate = coordinator; editor.string = before
            withExtendedLifetime(coordinator) { editor.insertText(authored, replacementRange: expectedRange) }
            try require(receivedRange == expectedRange && editor.string == authored && (home ? store.botSetup.goal : store.draft) == authored, "NSTextView replacement did not reach the exact native composer edit callback")
        }
        store.isConnected = true
        var cases = [String]()

        // Both catalogs share one selected reference in the original composer.
        enter(.chat, "chat-a", base: "HUMAN_CHAT_BASE")
        try require(image(imageA), "Image A did not prepare Chat")
        try require(store.draft == imageA.draft + "\nHUMAN_CHAT_BASE", "Initial selection changed the human Chat brief")
        try require(image(imageB), "Image B did not prepare Chat")
        try require(store.draft == imageB.draft + "\nHUMAN_CHAT_BASE" && !store.draft.contains(imageA.prompt), "Selecting B stacked image A")
        let repeatedB = store.draft
        try require(image(imageB) && store.draft == repeatedB, "Fresh request for the same image duplicated it")
        try require(effect(motionA) && store.draft == motionA.prompt + "\nHUMAN_CHAT_BASE", "Image to motion did not replace the same reference slot")
        try require(effect(motionB) && store.draft == motionB.prompt + "\nHUMAN_CHAT_BASE", "Motion A to B stacked references")
        try require(image(imageA) && store.draft == imageA.draft + "\nHUMAN_CHAT_BASE", "Motion to image did not replace the same reference slot")
        try retained("HUMAN_CHAT_BASE", "chat-a", mode: .chat)
        cases.append("Chat A/B, image/motion shared reference, repeated selection, files and quotes")

        // Track current authored text, including UTF-16 offsets and both sides
        // of the owned range; an old saved human draft is never authoritative.
        let prefix = "👩🏽‍🎨 e\u{301} 手写前缀\n", suffix = "\nHUMAN_APPENDED_SUFFIX"
        store.draft = prefix + store.draft
        store.draft += suffix
        try require(image(imageB), "Selection after human edits failed")
        try require(store.draft == prefix + imageB.draft + "\nHUMAN_CHAT_BASE" + suffix, "Replacement discarded or displaced authored prefix/suffix")
        let modified = store.draft.replacingOccurrences(of: "请根据下面的描述生成一张图片", with: "MANUAL_INSIDE_AUTO")
        try require(modified != store.draft, "Fixture did not edit the selected reference")
        store.draft = modified
        try require(effect(motionA) && store.draft == prefix + motionA.prompt + "\nHUMAN_CHAT_BASE" + suffix, "A new reference did not replace the prior edited auto block")
        let beforeRewrite = store.draft
        store.applyComposerEdit(before: beforeRewrite, after: "HUMAN_WHOLESALE_REWRITE 👩🏽‍🎨", range: NSRange(location: 0, length: beforeRewrite.utf16.count))
        try require(image(imageB) && store.draft == imageB.draft + "\nHUMAN_WHOLESALE_REWRITE 👩🏽‍🎨", "Wholesale manual rewrite was erased as an old auto block")
        store.draft = ""
        try require(image(imageA) && store.draft == imageA.draft, "Clearing the composer resurrected an old human draft or reference")
        store.draft = "HUMAN_NEW_BRIEF_AFTER_CLEAR"
        try require(effect(motionB) && store.draft == motionB.prompt + "\nHUMAN_NEW_BRIEF_AFTER_CLEAR", "Selection after clear used stale ownership")
        cases.append("UTF16 prefix/suffix, edited reference replacement, wholesale rewrite, clear without resurrection")

        // The human prefix intentionally shares the reference's first chars.
        // A longest-common-prefix diff alone misclassifies this as owned text.
        enter(.chat, "exact-native-owner", base: "HUMAN_NATIVE_BASE")
        try require(image(imageA), "Shared-prefix fixture selection failed")
        let sharedPrefix = "请用户前缀 👩🏽‍🎨 e\u{301}\n", sharedBoundary = "请用户边界前缀\n"
        store.draft = sharedPrefix + store.draft
        try require(image(imageB) && store.draft == sharedPrefix + imageB.draft + "\nHUMAN_NATIVE_BASE", "A same-first-character human prefix at offset zero was swallowed")
        let boundaryRange = NSRange(location: sharedPrefix.utf16.count, length: 0)
        store.draft = (store.draft as NSString).replacingCharacters(in: boundaryRange, with: sharedBoundary)
        try require(effect(motionA) && store.draft == sharedPrefix + sharedBoundary + motionA.prompt + "\nHUMAN_NATIVE_BASE", "A same-first-character prefix at the owned boundary was swallowed")
        store.draft = ""; try require(image(imageA), "Native rewrite fixture selection failed")
        let nativeRewrite = "请用户整段手写替换" + store.draft.suffix(1)
        try nativeReplaceAll(nativeRewrite)
        try require(effect(motionB) && store.draft == motionB.prompt + "\n" + nativeRewrite, "A real select-all rewrite sharing leading/trailing chars was erased on reselection")
        cases.append("Shared-character prefix/boundary and real NSTextView select-all intent with matching punctuation")

        // Original Code task settings and drafts survive repeated browsing.
        enter(.code, "code-a", base: "HUMAN_CODE_BASE")
        store.selectPlanning(); store.codeUseWorktree = true; store.codeAdditionalFolders = [folder.path]
        store.isRunning = true
        try require(image(imageA) && effect(motionA) && image(imageB), "Busy Code could not replace its selection")
        try require(store.draft == imageB.draft + "\nHUMAN_CODE_BASE" && store.planning && store.codeUseWorktree && store.codeAdditionalFolders == [folder.path] && store.workspace == folder.path && store.isRunning, "Replacement changed Code project/task settings")
        try retained("HUMAN_CODE_BASE", "code-a", mode: .code)
        store.isRunning = false
        let codeDraft = store.draft
        enter(.chat, "chat-b", base: imageA.draft + "\nHUMAN_FOREIGN_LITERAL")
        try require(image(imageB) && store.draft == imageB.draft + "\n" + imageA.draft + "\nHUMAN_FOREIGN_LITERAL", "A literal reference copied into another mode was removed as owned text")
        await store.openSession(.init(id: "code-a", title: "Code A", cwd: folder.path, updatedAt: ""))
        try require(store.mode == .code && store.draft == codeDraft, "Returning to the parked Code task lost its current draft")
        try require(effect(motionB) && store.draft == motionB.prompt + "\nHUMAN_CODE_BASE", "Restored Code draft lost reference ownership")
        try retained("HUMAN_CODE_BASE", "code-a", mode: .code)
        cases.append("Code task settings, busy preparation, mode/session foreign literal and restored owner")

        // Stale visits, RPC answers and duplicate transactions never mutate
        // either the current text or its next successful replacement.
        store.page = .artifacts; let staleVisit = store.artifactGalleryContext!, owner = store.profile
        store.page = .conversation; store.page = .artifacts
        let unchanged = store.draft
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: owner, library: images, context: staleVisit) && store.draft == unchanged, "An old gallery visit mutated the current draft")
        try require(!store.useImagePrompt(wire(imageA.id, "stale"), profile: owner, library: images) && store.draft == unchanged, "A stale catalog mutated the draft")
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: "foreign-profile", library: images) && store.draft == unchanged, "A foreign profile changed the draft")
        store.isSubmitting = true
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: owner, library: images) && store.draft == unchanged, "A submission-time click changed the draft")
        store.isSubmitting = false
        store.client.onQuestion?(.number(6412), .object(["sessionId": .string("code-a"), "mode": .string("form"), "message": .string("Choose format"), "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string"), "enum": .array([.string("A"), .string("B")])])])])]))
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: owner, library: images) && store.draft == unchanged && !store.questions.isEmpty, "A selection answered a pending native question")
        store.questions = []
        let chosen = wire(imageA.id, images.catalog.revision)
        try require(image(imageA, request: chosen) && store.draft == imageA.draft + "\nHUMAN_CODE_BASE", "Failed requests corrupted reference ownership")
        let once = store.draft
        try require(!image(imageA, request: chosen) && store.draft == once, "A duplicate RPC request mutated the draft")
        try require(effect(motionA) && store.draft == motionA.prompt + "\nHUMAN_CODE_BASE", "A duplicate/refused request corrupted the next replacement")
        cases.append("Stale visit/catalog/profile, duplicate request, submit and pending-question refusal")

        // Native room and canonical drafts keep ownership with their own text.
        var botRevision = "b1", roomRevision = "r1", sends = 0, rejectSend = false
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "room_snapshot": return .object([:])
            case "list":
                return .object(["bots": .array([.object(["id": .string("bot-a"), "name": .string("Fixture Bot"), "sessionID": .string("bot-canonical"), "workspace": .string(folder.path), "revision": .string(botRevision)])]),
                    "rooms": .array([.object(["id": .string("room-a"), "name": .string("Room A"), "memberIDs": .array([.string("bot-a")]), "revision": .string(roomRevision)]), .object(["id": .string("room-b"), "name": .string("Room B"), "memberIDs": .array([.string("bot-a")]), "revision": .string("r1")])])])
            case "message": if rejectSend { throw RPCError("Controlled admission refusal") }; sends += 1; return .object(["accepted": .bool(true), "client_event_id": fields["request_id"] ?? .null])
            default: throw RPCError("Unexpected native mutation in a replacement fixture")
            }
        }
        await store.refreshBotTeam()
        enter(.bot, "bot-canonical", base: "HUMAN_BOT_BASE")
        try require(image(imageA) && effect(motionA) && store.draft == motionA.prompt + "\nHUMAN_BOT_BASE", "Canonical Bot stacked selections")
        let canonicalDraft = store.draft
        store.openBotRoom("room-a"); store.draft = "HUMAN_ROOM_A"; store.attachments = [attachment]; _ = store.addComposerQuote("Room A quote", source: "fixture")
        try require(image(imageA) && image(imageB) && store.draft == imageB.draft + "\nHUMAN_ROOM_A", "Room A stacked image references")
        store.openBotRoom("room-b"); store.draft = imageA.draft + "\nHUMAN_ROOM_B_FOREIGN_LITERAL"
        try require(effect(motionA) && store.draft == motionA.prompt + "\n" + imageA.draft + "\nHUMAN_ROOM_B_FOREIGN_LITERAL", "Room A ownership leaked into Room B")
        store.openBotRoom("room-a")
        try require(effect(motionB) && store.draft == motionB.prompt + "\nHUMAN_ROOM_A" && store.attachments.map(\.id) == [attachment.id] && store.composerQuotes.first?.text == "Room A quote", "Restored room lost text, files, quote or owned range")
        store.page = .artifacts; let oldRoom = store.artifactGalleryContext!; roomRevision = "r2"; await store.refreshBotTeam()
        let roomDraft = store.draft
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: store.profile, library: images, context: oldRoom) && store.draft == roomDraft, "A stale room revision changed the draft")
        try require(image(imageA) && store.draft == imageA.draft + "\nHUMAN_ROOM_A", "A new visit after room revision change stacked the old reference")
        await store.openSession(.init(id: "bot-canonical", title: "Canonical", cwd: folder.path, updatedAt: ""))
        try require(store.draft == canonicalDraft && store.mode == .bot && store.botRoomID == nil, "Canonical draft was replaced by a room draft")
        try require(image(imageB) && store.draft == imageB.draft + "\nHUMAN_BOT_BASE", "Restored canonical Bot lost reference ownership")
        store.page = .artifacts; let oldBot = store.artifactGalleryContext!; botRevision = "b2"; await store.refreshBotTeam()
        try require(!store.useImagePrompt(wire(imageA.id, images.catalog.revision), profile: store.profile, library: images, context: oldBot), "A stale Bot revision changed the draft")
        try require(effect(motionB) && store.draft == motionB.prompt + "\nHUMAN_BOT_BASE", "Canonical revision refresh orphaned the prior selected reference")
        cases.append("Canonical/room restore, independent room literals, revision retirement without orphaned references")

        // Home owns a different composer, including automatic/manual recipient.
        store.newConversation(.bot); store.prepareBotHome(); store.botSetup.goal = "HUMAN_HOME_BASE"; store.botSetup.files = [attachment]
        try require(image(imageA) && effect(motionA) && image(imageB) && store.botSetup.goal == imageB.draft + "\nHUMAN_HOME_BASE" && store.page == .botHome && store.botHomeTarget == .automatic && store.botSetup.files.map(\.id) == [attachment.id], "Bot Home stacked selections or changed target/files")
        store.botSetup.goal += "\nHUMAN_HOME_SUFFIX"
        try require(effect(motionB) && store.botSetup.goal == motionB.prompt + "\nHUMAN_HOME_BASE\nHUMAN_HOME_SUFFIX", "Home replacement lost appended human text")
        store.selectBotHomeRecipient(.coworker("bot-a"), revision: botRevision)
        try require(image(imageA) && store.botSetup.goal == imageA.draft + "\nHUMAN_HOME_BASE\nHUMAN_HOME_SUFFIX" && store.botHomeTarget == .coworker("bot-a"), "Home recipient selection changed or stacked its reference")
        cases.append("Bot Home goal/files, appended text and automatic/manual recipient")

        store.botSetup.goal = ""; try require(image(imageA), "Home shared-prefix fixture selection failed")
        store.botSetup.goal = sharedPrefix + store.botSetup.goal
        try require(image(imageB) && store.botSetup.goal == sharedPrefix + imageB.draft, "Home same-first-character human prefix was swallowed")
        store.botSetup.goal = (store.botSetup.goal as NSString).replacingCharacters(in: boundaryRange, with: sharedBoundary)
        try require(effect(motionA) && store.botSetup.goal == sharedPrefix + sharedBoundary + motionA.prompt, "Home same-first-character owned-boundary prefix was swallowed")
        let nativeHomeRewrite = "请用户首页整段手写替换："
        try nativeReplaceAll(nativeHomeRewrite, home: true)
        try require(image(imageA) && store.botSetup.goal == imageA.draft + "\n" + nativeHomeRewrite && store.botSetup.files.map(\.id) == [attachment.id], "Home native select-all intent lost rewritten human text or files")
        cases.append("Bot Home shared-character boundaries and real native select-all edit callback")

        // Admission failure retains the unsent owner; successful send releases
        // it. No real Pi process or model is used by these native routes.
        store.openBotRoom("room-a"); rejectSend = true
        let unsent = store.draft
        await store.send()
        try require(store.draft == unsent && store.botError != nil && sends == 0, "A refused room send erased its unsent draft")
        try require(image(imageB) && store.draft == imageB.draft + "\nHUMAN_ROOM_A", "Refused room admission lost selection ownership")
        rejectSend = false; await store.send()
        try require(store.draft.isEmpty && sends == 1, "Accepted room send did not clear the composer")
        store.draft = imageA.draft + "\nHUMAN_AFTER_SEND_LITERAL"
        try require(effect(motionA) && store.draft == motionA.prompt + "\n" + imageA.draft + "\nHUMAN_AFTER_SEND_LITERAL", "Send left stale ownership on newly authored text")
        cases.append("Rejected room send keeps owner; accepted send releases owner")

        enter(.code, "queue-owner", base: "HUMAN_QUEUE_BASE")
        try require(image(imageA), "Queue fixture selection failed")
        store.draft = " \n  HUMAN_QUEUE_PREFIX 👩🏽‍🎨\n" + store.draft
        store.draft += "\n "
        store.isRunning = true; store.queueCodePrompt()
        try require(store.draft.isEmpty && store.queuedPrompts.count == 1, "Code queue did not clear the original composer")
        let queued = store.queuedPrompts[0]
        store.editQueuedPrompt(queued)
        try require(image(imageB) && store.draft == "HUMAN_QUEUE_PREFIX 👩🏽‍🎨\n" + imageB.draft + "\nHUMAN_QUEUE_BASE", "Editing a trimmed queued prompt lost or displaced reference ownership")
        store.isRunning = false
        cases.append("Code queue submission and edit restore the original reference range")

        // The ACP client is deliberately unstarted. Real send() reaches its
        // admission failure and restores the exact source and owned range.
        enter(.chat, "preflight-owner", base: "HUMAN_ADMISSION_BASE")
        try require(image(imageA), "Admission fixture selection failed")
        let preflightDraft = store.draft
        await store.send()
        try require(store.draft == preflightDraft && store.error != nil && store.attachments.map(\.id) == [attachment.id] && store.composerQuotes.first?.text == "Human quote for preflight-owner", "Unready ACP admission did not restore original composer data")
        try require(image(imageB) && store.draft == imageB.draft + "\nHUMAN_ADMISSION_BASE", "Failed main-composer admission restored text without its selected-reference ownership")
        cases.append("Main composer ACP admission failure restores text and reference ownership")

        // A profile change cannot authorize erasing a literal in a new draft.
        store.profile = "other-profile"; store.newConversation(.chat); store.sessionID = "foreign-profile-session"
        store.workspace = folder.path; store.draft = imageA.draft + "\nHUMAN_OTHER_PROFILE"
        try require(image(imageB) && store.draft == imageB.draft + "\n" + imageA.draft + "\nHUMAN_OTHER_PROFILE", "Old-profile selection ownership erased another profile's authored text")
        cases.append("Profile foreign literal isolation")

        let output = root.appendingPathComponent("Artifacts/prompt-library-20261116")
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["cases": cases, "passed": cases.count, "nativeTextEditCallbacks": nativeTextEdits, "nativeRoomSends": sends, "realModelCalls": 0,
            "scope": "Production AppStore draft actions, real NSTextView.insertText/NativeComposer edit callbacks and native in-memory room admission. No physical input, real ACP/model execution or app restart persistence."], options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("draft-replacement-verification.json"))
        print("PASS: \(cases.count) native draft-replacement groups: shared image/motion slot, manual text/UTF16 and exact NSTextView intents, clear, files/quotes/Code settings, profile/session/room/Home ownership, stale/refused/duplicate requests, room send and Code queue/edit; \(nativeTextEdits) real native editor callbacks, no real model calls")
    }
}

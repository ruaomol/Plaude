import AppKit
import PiKit
@testable import Plaude

@main struct BotRailPreviewChecks {
    @MainActor static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); app.terminate(nil) }
            catch { fputs("Bot rail preview checks failed: \(error)\n", stderr); exit(1) }
        }
        app.run()
    }
    @MainActor static func run() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bot-rail-preview-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "bot-rail-preview-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defaults.set("hover-owner", forKey: "piProfile")
        defer { defaults.removePersistentDomain(forName: suite) }
        func item(_ id: String, _ kind: TranscriptItem.Kind, _ text: String, _ seconds: Double) -> TranscriptItem {
            var value = TranscriptItem(id: id, kind: kind, text: text); value.timestamp = Date(timeIntervalSince1970: seconds); return value
        }
        let archive = BotCallArchive(defaults: defaults), lifetime = UUID().uuidString
        archive.begin(owner: "hover-owner", lifetime: lifetime, target: .coworker(id: "a", session: "canonical-a"), revision: "r1", name: "A", at: Date(timeIntervalSince1970: 22))
        archive.syncVoice(owner: "hover-owner", lifetime: lifetime, items: [
            item("voice-user", .user, "Spoken question", 23),
            item("voice-answer", .assistant, "Actual ended call reply", 25)], speaker: "a", name: "A")
        archive.end(owner: "hover-owner", lifetime: lifetime, at: Date(timeIntervalSince1970: 30))
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: folder.appendingPathComponent("sessions.json"))
        store.profile = "hover-owner"
        defer { store.shutdown() }
        var revision = "r1", reads = 0, roomEvents: [JSON] = []
        var delayed: [String: CheckedContinuation<JSON, Error>] = [:]
        func reply(_ id: String, kind: String = "coworker", revision: String = "r1") -> JSON {
            .object(["kind": .string(kind), "id": .string(id), "revision": .string(revision),
                     "sessionID": .string(kind == "room" ? "" : "canonical-" + id), "source": .string("reply"),
                     "text": .string("Native bounded reply " + id), "atMs": .number(45_000), "role": .string("assistant"),
                     "speakerID": .string("a")])
        }
        store.botTransport = { fields in
            if fields["action"]?.string == "rail_preview" {
                reads += 1
                let id = fields["bot_id"]?.string ?? fields["room_id"]?.string ?? ""
                if id == "b" { return reply(id) }
                return try await withCheckedThrowingContinuation { delayed[id] = $0 }
            }
            return .object(["bots": .array(["a", "b", "c"].map { id in .object([
                "id": .string(id), "name": .string(id.uppercased()), "sessionID": .string("canonical-" + id),
                "workspace": .string(folder.path), "revision": .string("r1")]) }),
                "rooms": .array([.object(["id": .string("room"), "name": .string("Room"), "memberIDs": .array([.string("a")]), "leadID": .string("a"), "revision": .string(revision)])]),
                "tasks": .array([]), "activity": .array([]), "links": .array([]), "roomLogs": .object(["room": .object(["events": .array(roomEvents)])]), "roomStates": .object([:])])
        }
        store.isConnected = true; store.newConversation(.bot)
        await store.refreshBotTeam()
        store.sessionID = "canonical-a"
        store.transcript.items = [item("user", .user, "Actual question", 10),
                                  item("answer", .assistant, "Actual earlier reply", 20)]
        store.draft = "The target's actual draft"
        func require(_ condition: Bool, _ message: String) throws { if !condition { throw RPCError(message) } }
        func text(_ kind: String = "coworker", _ id: String = "a") -> String { store.botRailPreview(kind: kind, id: id)?["text"] as? String ?? "" }
        try require(text() == store.draft, "Draft did not precede reply/call excerpt")
        store.permissions = [.init(rpcID: .string("actual-rpc"), params: .object([:]))]
        try require(store.botRailPreview(kind: "coworker", id: "a")?["source"] as? String == "pending", "Actual approval did not precede draft")
        store.permissions = []
        let whitespaceQuestion = UserQuestionRequest(rpcID: .string("whitespace-question"), params: .object([
            "mode": .string("form"), "sessionId": .string("canonical-a"), "message": .string(" "),
            "requestedSchema": .object(["properties": .object(["answer": .object(["type": .string("string")])])])]))!
        store.questions = [.init(request: whitespaceQuestion, itemID: "missing-prompt")]
        try require(text() == InterfaceLanguage.text("等待你的回答", locale: store.interfaceLocale), "A real pending request rendered an empty preview line")
        store.questions = []; store.draft = ""
        try require(text() == "Actual ended call reply", "Latest ended call's true speech was not available without restoring a call")
        store.transcript.items.append(item("new-answer", .assistant, "Newer canonical reply", 40))
        try require(text() == "Newer canonical reply", "An older call displaced the newer real canonical reply")
        await store.loadBotRailPreview(kind: "coworker", id: "a", revision: "r1", requestID: UUID().uuidString)
        try require(reads == 0, "A loaded target performed an unnecessary native history read")
        await store.loadBotRailPreview(kind: "coworker", id: "b", revision: "r1", requestID: UUID().uuidString)
        try require(text("coworker", "b") == "Native bounded reply b" && reads == 1, "Unloaded target did not use the bounded native excerpt")
        await store.loadBotRailPreview(kind: "coworker", id: "b", revision: "r1", requestID: UUID().uuidString)
        try require(reads == 1, "Repeated hover bypassed the bounded preview cache")
        let request = UUID().uuidString
        let task = Task { @MainActor in await store.loadBotRailPreview(kind: "coworker", id: "c", revision: "r1", requestID: request) }
        for _ in 0..<100 where delayed["c"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        try require(delayed["c"] != nil, "Controlled native excerpt did not start")
        store.cancelBotRailPreview(requestID: request)
        delayed.removeValue(forKey: "c")?.resume(returning: reply("c")); await task.value
        try require(text("coworker", "c").isEmpty, "A cancelled hover callback populated a retired card/cache")
        let roomTask = Task { @MainActor in await store.loadBotRailPreview(kind: "room", id: "room", revision: "r1", requestID: UUID().uuidString) }
        for _ in 0..<100 where delayed["room"] == nil { try await Task.sleep(for: .milliseconds(10)) }
        try require(delayed["room"] != nil, "Controlled room excerpt did not start")
        revision = "r2"; await store.refreshBotTeam()
        delayed.removeValue(forKey: "room")?.resume(returning: reply("room", kind: "room")); await roomTask.value
        try require(text("room", "room").isEmpty, "A late old-revision room excerpt survived a roster change")
        roomEvents = [("a", "Current member reply", 50.0), ("departed", "Foreign member text", 90.0)].map { speaker, text, stamp in .object([
            "kind": .string("message.member"), "created_at": .number(stamp),
            "payload": .object(["member_id": .string(speaker), "text": .string(text)])]) }
        await store.refreshBotTeam()
        try require(text("room", "room") == "Current member reply" && store.botRailPreview(kind: "room", id: "room")?["speakerName"] as? String == "A", "Local room preview admitted an unknown/departed sender or lost its real name")
        try require(store.sessionID == "canonical-a" && store.mode == .bot && store.permissions.isEmpty && store.draft.isEmpty, "Hover reads navigated or altered the actual composer/RPC")
        print("PASS: pending/draft/real reply/call priority, bounded native cache, cancellation/revision rejection, and no navigation/model/RPC mutation")
    }
}

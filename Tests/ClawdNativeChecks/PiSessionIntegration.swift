import AppKit
import ScreenCaptureKit
import PiKit
@testable import Plaude

/// Runs against the installed Pi RPC with a disposable home. An in-memory fixture provider exercises tools without an account or network.
@main struct PiSessionIntegration {
    @MainActor static func main() async throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        try checkStream()
        let fm = FileManager.default
        guard let path = ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              path.contains("/plaude-probe-"), fm.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: path).resolvingSymlinksInPath().path,
              !fm.fileExists(atPath: PiRuntime.sessions.path) else { throw RPCError("Expected a fresh, isolated home (\(PiRuntime.root.path), \(ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"] ?? "unknown"))") }
        try PiRuntime.prepareDirectories()
        func assertThat(_ ok: Bool, _ message: String) throws {
            if !ok { throw RPCError(message) }
        }
        func seed(_ id: String) throws -> URL {
            let file = PiRuntime.sessions.appendingPathComponent("2026-01-01T00-00-00-000Z_\(id).jsonl")
            let stamp = "2026-01-01T00:00:00.000Z"
            let rows: [[String: Any]] = [
                ["type":"session", "id":id, "version":3, "timestamp":stamp, "cwd": PiRuntime.workspace.path],
                ["type":"message", "id":"abcd1234", "parentId":NSNull(), "timestamp":stamp,
                 "message":["role":"user","content":[["type":"text", "text":"Fixture \(id)"]],"timestamp":1767225600000] as [String:Any]],
                ["type":"message", "id":"abcd1235", "parentId":"abcd1234", "timestamp":stamp,
                 "message":["role":"assistant","content":[["type":"thinking","thinking":"Trace"],["type":"text","text":"**Reply**"]],
                            "api":"openai-completions","provider":"test","model":"fixture","usage":["input":10,"output":40],
                            "stopReason":"stop","timestamp":1767225600010] as [String:Any]]]
            var bytes = Data()
            for row in rows { bytes.append(try JSONSerialization.data(withJSONObject: row)); bytes.append(10) }
            try bytes.write(to: file, options: .withoutOverwriting)
            return file
        }
        let id = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased()
        let file = try seed(id), keep = try seed(second), before = try Data(contentsOf: keep)
        let suite = "plaude-probe-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let store = AppStore(starting:false, defaults:defaults, sessionIndexURL:PiRuntime.root.appendingPathComponent("probe.json"))
        defer { store.shutdown(); defaults.removePersistentDomain(forName:suite) }
        let extensions = PiRuntime.home.appendingPathComponent("agent/extensions")
        try fm.createDirectory(at: extensions, withIntermediateDirectories: true)
        try "fixture".write(to: PiRuntime.workspace.appendingPathComponent("fixture.txt"), atomically:true, encoding:.utf8)
        let receipts = extensions.appendingPathComponent("dialog-result.json")
        let fixture = """
        import { writeFileSync } from "node:fs"
        export default function(pi) {
          pi.registerCommand("plaude-dialog-test", {description:"test UI", handler:async(_,ctx)=>{
            ctx.ui.notify("test", "info")
            const accepted = await ctx.ui.confirm("Fixture approval", "Test this turn")
            const selection = await ctx.ui.select("Pick one", ["A","B"])
            const line = await ctx.ui.input("Value", "Text")
            const edit = await ctx.ui.editor("Edit", "initial")
            const expired = await ctx.ui.confirm("Expiry", "Do not answer", { timeout: 250 })
            writeFileSync(process.env.PI_CODING_AGENT_DIR + "/extensions/dialog-result.json", JSON.stringify({accepted, selection, line, edit, expired}))
          }})
        }
        """
        try fixture.write(to: extensions.appendingPathComponent("fixture.ts"), atomically: true, encoding: .utf8)
        try await store.client.start(executable: PiRuntime.executable)
        store.isConnected = true
        let registry = try await store.client.request("_plaude/model_catalog")
        guard case .array(let rows) = registry["availableModels"], !rows.contains(where: { $0["modelId"].string == "unknown:unknown" }),
              registry["currentModelId"].string != "unknown:unknown" else { throw RPCError("Invalid Pi model catalog") }
        await store.refreshSessions()
        guard let row = store.sessions.first(where: { $0.id == id }), store.sessions.count == 2 else {
            throw RPCError("Catalog mismatch \(store.sessions.count): " + (store.sessionCatalogError ?? ""))
        }
        await store.openSession(row)
        try assertThat(store.transcript.items.map(\.kind) == [.user, .thought, .assistant] && store.transcript.items.last?.text == "**Reply**",
                       "Pi history mismatch: " + (store.error ?? ""))
        try assertThat(store.commands.contains { $0["name"].string == "plaude-dialog-test" }, "Missing real command catalog")
        let initial = try store.client.approvalState(sessionID: id)
        try assertThat(initial.mode == .smart, "Expected smart defaults")
        store.selectApprovalMode(.manual)
        try assertThat(try store.client.approvalState(sessionID: id).mode == .manual && store.client.approvalState(sessionID: second).mode == .smart, "Policy leaked")
        let task = Task { try await store.client.request("session/prompt", params: ["sessionId":.string(id),
            "prompt":.array([.object(["type":.string("text"),"text":.string("/plaude-dialog-test")])])], timeout:12) }
        func wait(_ ready: () -> Bool) async throws {
            for _ in 0..<160 {
                if ready() { return }
                try await Task.sleep(for: .milliseconds(15))
            }
            throw RPCError("No matching Pi UI event")
        }
        try await wait { !store.permissions.isEmpty }
        let first = store.permissions[0]
        try assertThat(!store.resolve(first, optionID: "invalid") && store.permissions.count == 1, "Lost pending approval")
        try assertThat(store.resolve(first, optionID: "allow_once") && !store.resolve(first, optionID: "allow_once"), "Duplicate approval")
        for answer in ["B","line","edited"] {
            try await wait { !store.questions.isEmpty }
            try assertThat(store.answerQuestion(store.questions[0], answer: .string(answer)), "Could not answer " + answer)
        }
        try await wait { !store.permissions.isEmpty }
        let expired = store.permissions[0]
        _ = try await task.value
        let receipt = try JSONDecoder().decode(JSON.self, from: Data(contentsOf:receipts))
        try assertThat(receipt["accepted"] == .bool(true) && receipt["selection"].string == "B" &&
                       receipt["line"].string == "line" && receipt["edit"].string == "edited" &&
                       receipt["expired"] != .bool(true) && store.permissions.isEmpty && !store.resolve(expired, optionID:"allow_once"), "Pi UI receipt mismatch")
        print("PASS: real Pi confirm/select/input/editor, notification isolation, expiry, invalid and duplicate responses")
        store.requestSessionDeletion([row])
        let removed = await store.confirmSessionDeletion()
        try assertThat(removed && !fm.fileExists(atPath:file.path), "Deletion failed: " + (store.error ?? ""))
        let unavailable = try await store.client.request("session/load", params:["sessionId": .string(id)])
        try assertThat(unavailable.isNull, "Deleted conversation could still be activated")
        await store.refreshSessions()
        try assertThat(store.sessions.map(\.id) == [second] && (try Data(contentsOf:keep)) == before, "Wrong neighbor or catalog after reload")
        let branch = try await store.client.request("session/fork", params:["sessionId":.string(second), "beforeUser":.number(0), "cwd":.string(PiRuntime.workspace.path)])
        let afterFork = try Data(contentsOf:keep)
        // Pi appends thinking_level_change on activation of an older session.
        // No original message may change and no new dialogue may be appended.
        let extra = try afterFork.dropFirst(before.count).split(separator:10).map { try JSONDecoder().decode(JSON.self, from:Data($0)) }
        try assertThat(!branch["sessionId"].string.isEmpty && branch["sessionId"].string != second &&
                       afterFork.starts(with:before) && extra.allSatisfy { $0["type"].string == "thinking_level_change" },
                       "Fork changed source messages")
        let effective = try await store.client.thinkingState(sessionID:branch["sessionId"].string)
        try assertThat(effective.levels == ["none"] && effective.current.level == "none", "Expected a single supported level")
        print("PASS: real Pi fork by user entry and actual thinking levels")
        let little = try await store.client.request("session/new", params: [
            "_meta": .object(["plaude": .object(["companionStyle": .string("call")])])])
        try assertThat(!little["sessionId"].string.isEmpty, "No Pi session for Little C")
        let bot = try await store.client.request("_plaude/bots", params: ["action": .string("create"),
            "workspace": .string(PiRuntime.workspace.path), "name": .string("Fixture")])["bot"]
        try fm.copyItem(at: URL(fileURLWithPath:"Tests/RuntimeBridge/fixtures/pi-offline-provider.ts"), to:extensions.appendingPathComponent("offline.ts"))
        do {
            let config = try await store.companionService("get")
            let saved = try await store.companionService("save", fields:["patch":.object(["callModel":.string("fixture:vision")]),"revision":config["revision"]])
            let current = try await store.companionService("get")
            try assertThat(saved == current && saved["callModel"].string == "fixture:vision", "Missing persisted model")
            let call = try await store.client.request("session/new", params: [
                "_meta": .object(["plaude": .object(["companionStyle": .string("call")])])])
            let sid = call["sessionId"]
            let choices = call["models"]["availableModels"].array.map(ModelChoice.init)
            try assertThat(choices.contains { $0.id == "fixture:vision" && $0.supportsImages == true } &&
                           choices.contains { $0.id == "fixture:test" && $0.supportsImages == false }, "Missing call menu input capabilities")
            let previous = store.client.onUpdate, validation = store.client.validateScreenTurn
            defer { store.client.onUpdate = previous; store.client.validateScreenTurn = validation }
            let frameID = UUID()
            store.client.validateScreenTurn = { $0 == sid.string && $1 == frameID.uuidString }
            var transcript = Transcript()
            store.client.onUpdate = { session, event in if session == sid.string { transcript.apply(event) } }
            let bitmap = NSImage(size:NSSize(width:660,height:180))
            bitmap.lockFocus()
            NSColor.white.setFill(); NSRect(x:0,y:0,width:660,height:180).fill()
            NSString(string:"PLAUDE 5729").draw(at:NSPoint(x:35,y:45),withAttributes:[.font:NSFont.systemFont(ofSize:76),.foregroundColor:NSColor.black])
            bitmap.unlockFocus()
            let jpeg = ClawdScreenOutput.jpeg(bitmap.cgImage(forProposedRect:nil,context:nil,hints:nil)!)!
            let frame = ClawdScreenFrames.Frame(generation:frameID,block:.object(["type":.string("image"),"mimeType":.string("image/jpeg"),"data":.string(jpeg.base64EncodedString())]),capturedAt:0,bytes:jpeg.count,digest:"test")
            for vision in [true,false] {
                let model:JSON = vision ? saved["callModel"] : .string("fixture:test")
                let actual = try await store.client.request("_plaude/companion",params:["sessionId":sid,"medium":.string("voice"),"modelId":model])
                try assertThat(actual["supportsImages"] == .bool(vision) && actual["modelId"] == model,"Incorrect input capabilities: " + actual.pretty)
                let payload = await ClawdScreenShare.screenBlocks(frame,textOnly:!vision)
                let prompt = [JSON.object(["type":.string("text"),"text":.string(vision ? "capture-proof":"ocr-proof")])] + payload
                var fields:[String:JSON] = ["sessionId":sid,"prompt":.array(prompt),"screenGeneration":.string(UUID().uuidString)]
                do { _ = try await store.client.request("session/prompt",params:fields); throw RPCError("Accepted revoked screen") } catch is CancellationError {}
                fields["screenGeneration"] = .string(frameID.uuidString)
                _ = try await store.client.request("session/prompt",params:fields,timeout:12)
                let output=transcript.items.last(where: { $0.kind == .assistant })?.text ?? ""
                try assertThat(output == (vision ? "JPEG " + String(jpeg.base64EncodedString().count) : "OCR received"), "Missing frame proof. " + output + " " + payload[0]["text"].string)
            }
            print("PASS: Pi call model persistence, actual provider receipt of JPEG and local OCR, revocation at submission")
        }
        if #available(macOS 14.4, *) {
            let target = NSWindow(contentRect:NSRect(x:140,y:180,width:510,height:200),styleMask:[.titled],backing:.buffered,defer:false)
            target.isReleasedWhenClosed=false
            let label=NSTextField(labelWithString:"PLAUDE 5729")
            label.font=NSFont.systemFont(ofSize:50)
            target.contentView=label
            target.orderFront(nil)
            let share=store.callScreenShare
            defer { share.endCall(); target.orderOut(nil) }
            let content=try await SCShareableContent.currentProcess
            guard let own=content.windows.first(where:{$0.windowID == UInt32(target.windowNumber)}) else { throw RPCError("Missing fixture window") }
            share.presentPicker={ _ in }
            share.beginCall();share.choose()
            share.contentSharingPicker(.shared,didUpdateWith:SCContentFilter(desktopIndependentWindow:own),for:nil)
            try await wait { share.sharing }
            let first = await share.currentBlocks(generation:share.generation,textOnly:false)
            try assertThat(first.last?["type"].string=="image" && !share.awaitingFrame,"Lost initial frame")
            // Leave the owned fixture still beyond the observation TTL.
            try await Task.sleep(for:.milliseconds(5500))
            let session=try await store.submitFromCompanion("capture-proof",session:"__draft__",expectedMode:.chat,dialogueStyle:"call",callLifetime:"owned-fixture",medium:"voice")
            for _ in 0..<140 {
                if store.companionTranscript(session).contains(where:{$0.kind == .assistant}) { break }
                try await Task.sleep(for:.milliseconds(50))
            }
            let output = store.companionTranscript(session)
            try assertThat(output.contains(where:{ $0.kind == .assistant && $0.text.hasPrefix("JPEG ") }), "No shared image on actual AppStore voice path: " + share.sharingStatus + " " + output.map(\.text).joined())
            print("PASS: owned still window via ScreenCaptureKit to AppStore voice submission and Pi provider")
        }
        let peer = try await store.client.request("_plaude/bots", params: ["action": .string("create"),
            "workspace": .string(PiRuntime.workspace.path), "name":.string("Peer"), "model":.string("fixture:test")])["bot"]
        let room = try await store.client.request("_plaude/bots", params: ["action":.string("group"),
            "member_ids":.array([bot["id"],peer["id"]]),"name":.string("Test")])["room"]
        let identity = ["room_id":room["id"], "room_revision":room["revision"]]
        func roomRequest(_ action:String, _ fields:[String:JSON] = [:]) async throws -> JSON {
            var params = identity.merging(fields) { _, right in right }
            params["action"] = .string(action)
            return try await store.client.request("_plaude/bots",params:params)
        }
        let send: [String:JSON] = ["request_id":.string("test-send"),"text":.string("@Peer use-read")]
        let ack = try await roomRequest("message",send)
        try assertThat(ack["accepted"] == .bool(true), "Missing admission")
        _ = try await roomRequest("message",send)
        var approved = false, completed = false
        for _ in 0..<75 {
            let view = try await roomRequest("room_snapshot")
            if !approved, let pending = view["roomState"]["driver_status"]["pending_actions"].array.first {
                guard pending["kind"].string == "approval",pending["member_id"] == peer["id"],
                      pending["approval"]["command"].string == "fixture.txt" else { throw RPCError("Room did not run the expected tool: " + view.pretty) }
                var fields = ["choice":JSON.string("once")]
                for key in ["request_id","member_id","task_id","execution_generation"] { fields[key] = pending[key] }
                let response = try await roomRequest("approve",fields)
                approved = response["approved"] == .bool(true)
                do { _ = try await roomRequest("approve",fields); throw CancellationError() } catch is RPCError {}
            }
            if view["tasks"].array.first?["status"].string == "settled" {
                let events = view["roomLog"]["events"].array
                completed = events.count == 2 && events.last?["payload"]["text"].string == "Offline test response"
                break
            }
            try await Task.sleep(for:.milliseconds(90))
        }
        try assertThat(approved && completed, "Missing room approval or result")
        print("PASS: offline Pi room @recipient, tool_call confirmation, idempotent delivery, persisted reply")
        // Simulate interruption after admission. The composer and source file
        // are both unavailable to the retrying worker.
        var capture = identity
        capture["action"] = .string("message")
        capture["request_id"] = .string("file-message")
        capture["text"] = .string("@Peer verify-attachment")
        capture["blocks"] = .array([.object(["type":.string("resource"), "resource":.object([
            "uri":.string("file:///missing.txt"),"text":.string("captured-content")])])])
        let fileReceipt = try await DesktopBridge.call("bots", fields:capture)
        guard let fileTask = fileReceipt["dispatch"].array.first else { throw RPCError("Missing file admission") }
        let attempt = ["task_id":fileTask["id"], "member_id":peer["id"], "execution_generation":fileTask["executionGeneration"]]
        var interrupted = identity.merging(attempt) { _, new in new }
        interrupted["action"] = .string("room_result")
        interrupted["status"] = .string("deferred")
        _ = try await DesktopBridge.call("bots", fields:interrupted)
        _ = try await roomRequest("room_retry", attempt)
        var restored = false
        for _ in 0..<75 {
            let view = try await roomRequest("room_snapshot")
            if view["tasks"].array.last?["status"].string == "settled" {
                let events = view["roomLog"]["events"].array
                restored = events.count == 5 && events.last?["payload"]["text"].string == "Restored file"
                break
            }
            try await Task.sleep(for:.milliseconds(90))
        }
        try assertThat(restored, "Retry omitted captured attachment")
        print("PASS: Pi room retry uses captured file after interruption")
        try fm.removeItem(at: extensions.appendingPathComponent("offline.ts"))
        let loaded = try await store.client.request("session/load", params: ["sessionId":bot["sessionID"]])
        try assertThat(loaded["sessionId"] == bot["sessionID"] && !loaded["sessionId"].string.isEmpty, "Bot session load failed")
        let voice = try await store.client.request("_plaude/bot_voice", params: ["action":.string("connect"), "lifetime":.string("test"),
            "botID":bot["id"], "canonical":bot["sessionID"], "revision":bot["revision"]])
        try assertThat(!voice["sessionId"].string.isEmpty && voice["sessionId"] != bot["sessionID"], "Bot voice not isolated")
        _ = try await store.client.request("_plaude/bot_voice", params: ["action":.string("end"), "lifetime":.string("test")])
        let after = try await store.client.request("session/load", params: ["sessionId":bot["sessionID"]])
        try assertThat(after["sessionId"] == loaded["sessionId"], "End call stopped canonical session")
        let cleanup = try await store.client.withReleasedSessions([bot["sessionID"].string]) {
            try await store.client.request("_plaude/bots", params: ["action":.string("clear"), "bot_id":bot["id"],
                 "sessionID":bot["sessionID"], "revision":bot["revision"]])
        }
        try assertThat(cleanup["cleanup"]["verified"] == .bool(true) && cleanup["bot"]["sessionID"] != bot["sessionID"] &&
                       !fm.fileExists(atPath: bot["sessionFile"].string), "Clear did not rotate and delete the old bot session")
        print("PASS: isolated Pi sessions for Little C and Bot, foreground hangup, canonical reload and clear")
        print("PASS: real Pi get_state, switch_session, typed replay, active deletion, physical absence, preserved neighbor, catalog reload")
        // No live endpoint, no accounts, no discovery of the user's services.
        let values: JSON = .object(["name":.string("Fixture"),"url":.string("https://example.invalid/mcp"),"exposure":.string("codemode")])
        for operation in ["install","toggle","configure","remove"] {
            let fields: [String:JSON] = [
                "action":.string("prepare"), "operation":.string(operation), "kind":.string("connector"),
                "name":.string(operation == "install" ? "__custom__":"mcp:Fixture"), "enabled":.bool(false),
                "values": operation == "install" ? values : .object(operation == "configure" ? ["exposure":.string("deferred")] : [:])]
            let prepared = try await DesktopBridge.call("customizations",fields:fields)
            let txn=prepared["transaction"]
            try assertThat(prepared["requiresConsent"] == .bool(true) && !txn["id"].string.isEmpty, "Missing consent")
            let result=try await DesktopBridge.call("customizations",fields:["action":.string("apply"),"approved":.bool(true),
                "transactionID":txn["id"],"revision":txn["revision"]])
            try assertThat(result["ok"] == .bool(true) && result["entry"]["installed"] == .bool(operation != "remove"),"Pi MCP mutation failed")
            if operation=="toggle" { try assertThat(result["entry"]["enabled"] == .bool(false),"Toggle ignored") }
        }
        print("PASS: native DesktopBridge and Pi MCP add, disable, configure, remove in disposable home")
    }

    static func checkStream() throws {
        let timestamp = JSON.number(1767225600011)
        let answer = JSON.object(["role":.string("assistant"), "timestamp":timestamp,
            "content":.array([.object(["type":.string("thinking"),"thinking":.string("步骤")]),
                              .object(["type":.string("text"),"text":.string("完整正文")])])])
        let events = [JSON.object(["type":.string("message_start"),"message":answer]),
                      .object(["type":.string("message_update"),"assistantMessageEvent":.object([
                        "type":.string("thinking_delta"),"contentIndex":.number(0),"delta":.string("步骤")])]),
                      .object(["type":.string("message_update"),"assistantMessageEvent":.object([
                        "type":.string("text_delta"),"contentIndex":.number(1),"delta":.string("草稿")])]),
                      .object(["type":.string("message_end"),"message":answer])]
        var stream = PiTranscript(), live = Transcript(), replay = Transcript()
        for event in events { for update in stream.consume(event) { live.apply(update) } }
        for update in PiTranscript.history(answer, ordinal: 5) { replay.apply(update) }
        guard live.items == replay.items, live.items.map(\.text) == ["步骤","完整正文"] else {
            throw RPCError("Replay lost block identity or duplicated a corrected delta")
        }
        let malformed = JSON.object(["role": .string("assistant"), "timestamp": timestamp, "content": .array([
            .object(["type": .string("text"), "text": .string("[object Object],[object Object]最终追加")])
        ])])
        let segments: JSON = .array([
            .object(["type": .string("text"), "text": .string("正文")]),
            .object(["type": .string("image"), "text": .string("不应显示")])
        ])
        var recovered = PiTranscript()
        _ = recovered.consume(.object(["type": .string("message_start"), "message": malformed]))
        let updates = recovered.consume(.object(["type": .string("message_update"), "assistantMessageEvent": .object([
            "type": .string("text_delta"), "contentIndex": .number(0), "delta": segments
        ])]))
        let final = recovered.consume(.object(["type": .string("message_end"), "message": malformed]))
        guard updates.first?["content"]["text"].string == "正文", final.first?["content"]["text"].string == "正文最终追加",
              PiTranscript.history(malformed, ordinal: 0).first?["content"]["text"].string == "最终追加" else {
            throw RPCError("Structured Pi reply lost text or replayed the coercion prefix")
        }
    }
}

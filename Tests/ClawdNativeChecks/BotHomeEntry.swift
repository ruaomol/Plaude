import AppKit
import PiKit
@testable import Plaude

@main struct BotHomeEntryChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); NSApp.terminate(nil) }
            catch { fputs("FAIL: \(error)\n", stderr); exit(1) }
        }; NSApp.run()
    }
    @MainActor static func run() async throws {
        let output = URL(fileURLWithPath: "Artifacts/bot-home-work-entry", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.bot-home-entry." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = output.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        // Background Bot/Code session loads must retain the Provider field.
        // The composer shows the model; menus keep its route and extra notes.
        let provider = "xAI Grok OAuth (SuperGrok Premium+)"
        let modelID = "xai:grok-4.6"
        let model = ModelChoice(.object(["modelId": .string(modelID), "name": .string(provider + " · grok-4.6"),
            "description": .string("Provider: " + provider + " • Native vision • current")]))
        store.models = [model]; store.currentModelID = modelID
        for mode in WorkspaceMode.allCases {
            store.mode = mode
            precondition(store.modelName == "grok-4.6" && store.currentModelID == modelID && store.models[0].id == modelID
                && store.models[0].detail.contains(provider) && store.models[0].detail.contains("Native vision"),
                "Composer leaked provider/package metadata or changed the native model choice")
        }
        precondition(ModelChoice(id:"custom:work:route",name:"Grok · Fast",description:"Provider: Team endpoint • current").displayName == "Grok · Fast",
            "A model's own display name was split as provider metadata")
        store.mode = .chat; store.models = []; store.currentModelID = ""
        var rows: JSON = .object(["bots": .array([])])
        var creates = 0, bootstraps = 0, policyOwner = "", rejectRoom = true
        var roomMessages: [[String: JSON]] = []
        store.botTransport = { fields in
            if fields["action"]?.string == "room_snapshot" { return .object([:]) }
            if fields["action"]?.string == "create" { creates += 1; throw RPCError("Creation should require confirmation") }
            if fields["action"]?.string == "bootstrap" { bootstraps += 1; throw RPCError("Controlled resolver unavailable") }
            if fields["action"]?.string == "message" {
                roomMessages.append(fields)
                if rejectRoom { throw RPCError("Controlled room admission failure") }
                return .object(["accepted": .bool(true), "client_event_id": fields["request_id"] ?? .null])
            }
            precondition(fields["action"]?.string == "list")
            return rows
        }
        store.desktopTurnPreparation = { _, fields in policyOwner = fields["profile"]?.string ?? ""; throw RPCError("Controlled unready ACP") }
        store.isConnected = true; store.switchMode(.bot); await store.refreshBotTeam(); store.prepareBotHome()
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let pixels = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aG0sAAAAASUVORK5CYII=")!
        board.setData(pixels, forType: .png)
        precondition(store.pasteBotHomeAttachments(from: board))
        let file = store.botSetup.files[0]
        defer { try? FileManager.default.removeItem(at: file.url) }
        precondition(file.block["type"].string == "image" && Data(base64Encoded: file.block["data"].string) == pixels)
        store.botSetup.goal = "还没发送的事"
        await store.submitBotHome()
        precondition(store.botHomeTarget == .automatic && store.botHomeStep == .welcome && store.botHomeInputError != nil && store.botSetup.goal == "还没发送的事" && store.botSetup.files.count == 1 && creates == 0 && bootstraps == 1)
        for preset in BotHomePreset.allCases {
            store.botHomeStep = .welcome
            store.beginBotSetup(preset: preset)
            precondition(store.botHomeStep == .identity && store.botSetup.name == InterfaceLanguage.text(preset.name) && store.botSetup.role == InterfaceLanguage.text(preset.role))
            precondition(store.botSetup.goal == "还没发送的事" && store.botSetup.files[0].id == file.id && creates == 0)
        }
        rows = .object(["bots": .array([
            .object(["id": .string("home-a"), "name": .string("研究搭档"), "role": .string("研究"), "sessionID": .string("home-session-a"), "workspace": .string(output.path), "revision": .string("a1")]),
            .object(["id": .string("home-b"), "name": .string("网页搭档"), "role": .string("网页"), "sessionID": .string("home-session-b"), "workspace": .string(output.path), "revision": .string("b1")])]),
            "rooms": .array([.object(["id": .string("home-room"), "name": .string("研究搭档"), "memberIDs": .array([.string("home-a"), .string("home-b")]), "revision": .string("room-7")])])])
        await store.refreshBotTeam(); store.botHomeStep = .welcome
        store.beginBotSetup(preset: .research)
        precondition(store.botSetup.name == "研究搭档 2" && creates == 0)
        store.botHomeStep = .welcome; store.selectBotHomeRecipient(.coworker("home-b"), revision: "b1")
        store.selectBotHomeRecipient(.coworker("retired-or-forged-id"), revision: "stale")
        precondition(store.botHomeRecipient?.id == "home-b")
        await store.submitBotHome()
        precondition(store.page == .botHome && store.sessionID == nil && store.botHomeInputError != nil && store.botSetup.files[0].id == file.id && store.botSetup.goal == "还没发送的事")
        // A real parked conversation is selected, then the ordinary send path
        // rejects the controlled unready ACP. Input survives in that canonical
        // conversation, with no new session/profile or model call.
        store.sessionID = "home-session-b"; store.transcript.user("上次的上下文")
        store.newConversation(.bot)
        await store.submitBotHome()
        precondition(store.sessionID == "home-session-b" && store.activeBot?.id == "home-b" && store.draft == "还没发送的事" && store.attachments[0].id == file.id)
        precondition(store.botSetup.goal.isEmpty && store.botSetup.files.isEmpty && store.error != nil && creates == 0)
        do { _ = try await store.prepareDesktopTurn("home-session-b", fields: ["requireReady": .bool(true)]) } catch {}
        precondition(policyOwner == "home-b")
        // An existing unsent conversation draft must never be replaced or sent.
        store.transcript.user("已有记录"); store.draft = "对话原来的草稿"; store.attachments = []
        store.newConversation(.bot); store.botSetup.goal = "首页新的草稿"; store.botSetup.files = [file]
        await store.submitBotHome()
        precondition(store.draft == "对话原来的草稿" && store.attachments.isEmpty && store.botSetup.goal == "首页新的草稿" && store.botSetup.files[0].id == file.id)
        store.newConversation(.bot); store.botHomeSelection = .coworker("retired-or-forged-id")
        precondition(!store.canSubmitBotHome && store.botHomeRecipient == nil)
        // Room and colleague names may be identical. Their typed native IDs,
        // revision and normal room admission still determine the destination.
        store.selectBotHomeRecipient(.room("home-room"), revision: "room-7")
        store.selectBotHomeRecipient(.coworker("home-a"), revision: "stale")
        precondition(store.botHomeTarget == .room("home-room") && store.botHomeRecipient == nil && store.botHomeRoom?.name == "研究搭档")
        store.botSetup.goal = "交给群聊的输入"; store.botSetup.files = [file]
        await store.submitBotHome()
        precondition(store.botRoomID == "home-room" && store.draft == "交给群聊的输入" && store.attachments[0].id == file.id && store.botSetup.goal.isEmpty)
        precondition(roomMessages.count == 1 && roomMessages[0]["room_id"]?.string == "home-room" && roomMessages[0]["room_revision"]?.string == "room-7" && roomMessages[0]["blocks"]?.array.first == file.block)
        rejectRoom = false; await store.send()
        precondition(roomMessages.count == 2 && roomMessages[0]["request_id"] == roomMessages[1]["request_id"] && store.draft.isEmpty && store.attachments.isEmpty)
        store.draft = "群聊原有草稿"; store.newConversation(.bot)
        store.botSetup.goal = "首页保留的另一件事"; store.botSetup.files = [file]
        await store.submitBotHome()
        precondition(store.draft == "群聊原有草稿" && store.botSetup.goal == "首页保留的另一件事" && store.botSetup.files[0].id == file.id && roomMessages.count == 2)
        store.newConversation(.bot); rows = .object(["bots": .array([]), "rooms": .array([])]); await store.refreshBotTeam()
        precondition(!store.canSubmitBotHome && store.botHomeTarget == .room("home-room"))
        await store.submitBotHome()
        precondition(store.botHomeStep == .welcome && store.botSetup.goal == "首页保留的另一件事" && creates == 0, "A removed recipient silently started a new identity")
        let result: [String: Any] = ["passed": true, "scope": "Production AppStore with controlled unready ACP; no model call or real profile created", "screenshotPixelsPreserved": true, "automaticDefaultAndEmptyRosterFailureKeepsInput": true, "presetsOnlyPrepareIdentity": true, "presetKeepsInputAndFiles": true, "nameCollisionSuffix": true, "invalidRecipientRejected": true, "loadFailureKeepsHomeInput": true, "canonicalRecipientAndNativeProfile": true, "admissionFailureKeepsConversationInput": true, "existingConversationDraftProtected": true, "roomIDAndRevisionPreserved": true, "roomFailureKeepsInput": true, "roomRetryUsesSameRequest": true, "sameNameDestinationsSeparated": true, "existingRoomDraftProtected": true]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("home-entry.json"))
        print("PASS: Bot home presets, image paste, typed colleague/room destinations, room revision/admission/retry, and independent drafts")
    }
}

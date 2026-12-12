import AppKit
import PiKit
@testable import Plaude

@main struct BotAutomaticChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let output = URL(fileURLWithPath: "Artifacts/bot-home-recipient-picker", isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let suite = "plaude.bot-automatic." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        let index = output.appendingPathComponent(suite + ".json")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index)
        defer { store.shutdown(); defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index) }
        let specialist: JSON = .object(["id": .string("pinned-specialist"), "name": .string("Plaude"), "pinned": .bool(true), "sessionID": .string("specialist-session"), "workspace": .string(output.path), "revision": .string("s1")])
        let coordinator: JSON = .object(["id": .string("native-coordinator"), "name": .string("重命名协调"), "sessionID": .string("automatic-session"), "workspace": .string(output.path), "revision": .string("c1")])
        let roster: JSON = .object(["bots": .array([specialist, coordinator]), "rooms": .array([])])
        let resolved: JSON = .object(["coordinatorID": .string("native-coordinator"), "bots": .array([specialist, coordinator]), "rooms": .array([])])
        var bootstraps = 0, failure = true, suspended = false, response = resolved, listed = roster
        var gate: CheckedContinuation<Void, Never>?
        store.botTransport = { fields in
            switch fields["action"]?.string {
            case "list": return listed
            case "bootstrap":
                bootstraps += 1
                if suspended { await withCheckedContinuation { gate = $0 } }
                if failure { throw RPCError("Controlled native resolver unavailable") }
                return response
            default: throw RPCError("Automatic invented an independent send or creation action")
            }
        }
        store.desktopTurnPreparation = { _, _ in throw RPCError("Controlled unready ACP") }
        store.isConnected = true; store.switchMode(.bot); await store.refreshBotTeam(); store.prepareBotHome()
        precondition(store.botHomeTarget == .automatic && store.activeCoworkers.first?.id == "pinned-specialist")
        let fileURL = output.appendingPathComponent("automatic-attachment-" + UUID().uuidString + ".txt")
        try Data("Keep original attachment bytes".utf8).write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        store.botSetup.goal = "做个网页，安排同事一起核验"; store.addBotHomeAttachments([fileURL])
        let file = store.botSetup.files[0]
        await store.submitBotHome()
        precondition(store.page == .botHome && store.botHomeInputError != nil && store.botSetup.files[0].id == file.id && bootstraps == 1)
        // A missing native identity must not fall back to the first/pinned bot.
        failure = false; response = roster; await store.submitBotHome()
        precondition(store.page == .botHome && store.botHomeInputError != nil && store.botSetup.goal == "做个网页，安排同事一起核验")
        response = resolved; suspended = true
        let late = Task { await store.submitBotHome() }
        for _ in 0..<120 { if gate != nil { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(gate != nil && store.botSetupOpening)
        let admitted = bootstraps; await store.submitBotHome(); precondition(bootstraps == admitted)
        store.switchMode(.code); gate?.resume(); gate = nil; await late.value
        precondition(store.mode == .code && store.sessionID == nil && store.botSetup.files[0].id == file.id && !store.botSetupOpening)
        // Account changes invalidate the late snapshot before roster adoption.
        store.switchMode(.bot); store.prepareBotHome()
        let oldProfile = store.profile
        let other = Task { await store.submitBotHome() }
        for _ in 0..<120 { if gate != nil { break }; try await Task.sleep(for: .milliseconds(10)) }
        precondition(gate != nil); store.profile = "probe-other-profile"
        listed = .object(["bots": .array([]), "rooms": .array([])]); await store.refreshBotTeam()
        gate?.resume(); gate = nil; await other.value
        precondition(store.botCoworkers.isEmpty && store.botSetup.files[0].id == file.id && store.sessionID == nil)
        store.profile = oldProfile; suspended = false; listed = roster; await store.refreshBotTeam()
        // Park the canonical route. ACP admission is deliberately unavailable;
        // this proves route/draft ownership without invoking any model.
        store.sessionID = "automatic-session"; store.transcript.user("保留的上下文")
        store.newConversation(.bot); await store.submitBotHome()
        precondition(store.activeBot?.id == "native-coordinator" && store.sessionID == "automatic-session")
        precondition(store.draft == "做个网页，安排同事一起核验" && store.attachments[0].id == file.id && store.botSetup.goal.isEmpty && store.error != nil)
        store.transcript.user("已有记录"); store.draft = "协调对话未发草稿"; store.attachments = []
        store.newConversation(.bot); store.botSetup.goal = "首页另一份草稿"; store.botSetup.files = [file]
        await store.submitBotHome()
        precondition(store.activeBot?.id == "native-coordinator" && store.draft == "协调对话未发草稿" && store.attachments.isEmpty)
        precondition(store.botSetup.goal == "首页另一份草稿" && store.botSetup.files[0].id == file.id)
        store.botTransport = { fields in
            if fields["action"]?.string == "bootstrap" { throw RPCError("Invalid params", data: .object(["code": .string("bot_lifecycle_busy")])) }
            return roster
        }
        await store.beginBotTeam()
        precondition(store.botError == InterfaceLanguage.text("同事的管理操作仍在进行，请稍后重试。", locale: store.interfaceLocale))
        precondition(!store.botWorking && store.draft == "协调对话未发草稿" && store.botSetup.goal == "首页另一份草稿")
        let gatewayMessage = InterfaceLanguage.text("Pi 的 Bot 服务暂时不可用，请重试。", locale: store.interfaceLocale)
        let startupDiagnostic: JSON = .string("Gateway could not start: fixture native startup report")
        var attempts = 0
        store.botTransport = { fields in
            if fields["action"]?.string == "bootstrap" {
                attempts += 1
                precondition(fields["request_id"] == .string("automatic"))
                if attempts == 1 {
                    throw RPCError("Invalid params\n" + startupDiagnostic.pretty,
                        data: .object(["code": .string("bot_gateway_unavailable"), "error": startupDiagnostic]))
                }
                return resolved
            }
            throw RPCError("Invalid params\n" + startupDiagnostic.pretty, data: .object(["error": startupDiagnostic]))
        }
        store.page = .botTeam
        await store.beginBotTeam()
        precondition(store.botError == gatewayMessage && store.botGatewayBannerCanRetry && !store.botWorking)
        await store.retryBotGatewayBanner()
        precondition(attempts == 2 && store.botError == nil && store.page == .conversation && store.draft == "协调对话未发草稿")
        await store.refreshBotTeam()
        precondition(store.botTeamReadError == gatewayMessage, "Legacy startup errors leaked their raw diagnostic")
        let report: [String: Any] = ["passed": true, "scope": "Production AppStore and controlled native responses; no inference or user profile changed", "automaticDefault": true, "nativeCoordinatorIDNotRosterOrder": true, "missingCoordinatorRejected": true, "failureRetainsHomeInput": true, "repeatedSubmitGuarded": true, "lateNavigationDoesNotStealFocus": true, "lateProfileSnapshotRejected": true, "canonicalRouteAndOrdinaryAdmission": true, "existingCanonicalDraftProtected": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("automatic-appstore.json"))
        print("PASS: Automatic native identity, canonical route, draft retention, repeated submission and stale navigation/profile protection")
    }
}

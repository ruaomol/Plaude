import AppKit
import PiKit
@testable import Plaude

@main struct BotPreflightChecks {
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
        let suite = "plaude.bot-main-preflight." + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defaults.set(true, forKey: "independentRuntimeV1")
        let index = output.appendingPathComponent(suite + ".json"), file = output.appendingPathComponent(suite + ".txt")
        try Data("owned attachment".utf8).write(to: file)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: index); try? FileManager.default.removeItem(at: file) }
        func require(_ value: Bool, _ message: String) throws { if !value { throw RPCError(message) } }
        let records = ["fixture-bot-session": SessionMetadata(mode: .bot, cwd: output.path, botID: "fixture-bot-profile")]
        defaults.set(try JSONEncoder().encode(records), forKey: "sessionMetadata")
        defaults.set(["fixture-bot-profile"], forKey: "botDesktop.default")
        defaults.set([20.0, 50.0], forKey: "botDesktopPosition.default.fixture-bot-profile")
        defaults.set(true, forKey: "clawdSounds")
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index,
            sessionLibraryTransport: .init(delete: { _ in }, exists: { _ in false }, list: { _ in .object(["sessions": .array([])]) }))
        defer { store.shutdown() }
        try require(defaults.object(forKey: "botDesktop.default") == nil && defaults.object(forKey: "botDesktopPosition.default.fixture-bot-profile") == nil && defaults.bool(forKey: "clawdSounds"), "Retired preferences were not isolated from small C settings")
        var owner = ""
        store.desktopTurnPreparation = { _, fields in owner = fields["profile"]?.string ?? ""; throw RPCError("Policy unavailable for this check") }
        do { _ = try await store.prepareDesktopTurn("fixture-bot-session", fields: ["requireReady": .bool(true)]) } catch {}
        try require(owner == "fixture-bot-profile", "Bot main composer used the wrong native profile")
        let attachment = Attachment(url: file, block: .object(["type": .string("resource_link"), "uri": .string(file.absoluteString), "name": .string(file.lastPathComponent)]))
        store.isConnected = true; store.mode = .bot; store.sessionID = nil
        store.draft = "未发送的正文"; store.attachments = [attachment]
        await store.send()
        try require(store.draft == "未发送的正文" && store.attachments.first?.id == attachment.id && !store.transcript.items.contains { $0.kind == .user }, "Failed native admission lost the main Bot input")
        store.draft = ""; await store.send()
        try require(store.draft.isEmpty && store.attachments.first?.id == attachment.id && !store.transcript.items.contains { $0.kind == .user }, "Attachment-only preflight lost its input")
        let report: [String: Any] = ["passed": true, "scope": "Main Bot composer and production AppStore; controlled unready ACP client", "retiredPreferencesRemoved": true, "smallCPreferencesPreserved": true, "correctProfile": true, "mainDraftAndAttachmentRestored": true, "attachmentOnlyInputPreserved": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("preflight.json"))
        print("PASS: Main Bot profile, text/attachment preflight recovery and retired desktop preference cleanup")
    }
}

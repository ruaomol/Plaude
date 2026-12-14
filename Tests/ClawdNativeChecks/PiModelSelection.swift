import Foundation
import PiKit
@testable import Plaude

@main struct PiModelSelectionChecks {
    @MainActor static func main() async throws {
        let suite = "plaude.pi-model-selection." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let index = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: index)
        }
        let old = "custom:old:old-model"
        let new = "custom:new:cn:new-model"
        let unavailable = RPCError("Internal error", data: .object(["details": .string("model_resolution_failed")]))
        func catalog(_ active: String) -> JSON {
            .object(["currentModelId": .string(active), "availableModels": .array([old, new].map {
                .object(["modelId": .string($0), "name": .string($0)])
            })])
        }
        var requests: [String] = []
        var botSelections: [String] = []
        var seededSelections: [String] = []
        var botSyncFails = false
        var active = old
        var reject = true
        var decline = false
        var omitConfirmation = false
        var changeScope: (() -> Void)?
        let transport = ClawdSessionTransport(request: { method, params, _ in
            requests.append(method)
            switch method {
            case "_plaude/model_catalog":
                precondition(params.isEmpty || params == ["sessionId": .string("selected-session")])
                return catalog(active)
            case "session/new":
                precondition(params["_meta"]?["plaude"]["modelId"].string == new)
                if reject { throw unavailable }
                active = new
                return .object(["sessionId": .string("selected-session"), "models": catalog(active),
                                "_meta": .object(["plaude": .object(["modelId": .string(active)])])])
            case "session/set_model":
                precondition(params["sessionId"] == .string("selected-session"))
                if reject { throw unavailable }
                if decline { throw RPCError("Declined", data: .object(["code": .string("model_switch_cancelled")])) }
                if omitConfirmation { return .object([:]) }
                active = params["modelId"]!.string
                changeScope?()
                return .object(["_meta": .object(["plaude": .object(["modelId": .string(active)])])])
            case "_plaude/bot_model":
                let model = params["modelId"]!.string
                precondition(model == active)
                if params["seedIfAbsent"] == .bool(true) {
                    seededSelections.append(model)
                    return .object(["modelId": .string(old)])
                }
                botSelections.append(model)
                if botSyncFails { throw RPCError("Fixture Bot model could not be saved") }
                return .object(["modelId": .string(model)])
            default:
                throw RPCError("Unexpected fixture method " + method)
            }
        }, notify: { _, _ in }, bridge: { _, _, _ in .null })
        let store = AppStore(starting: false, defaults: defaults, sessionIndexURL: index, companionTransport: transport)
        defer { changeScope = nil; store.shutdown() }
        store.isConnected = true
        store.draft = "尚未发送的草稿"
        store.showModelPicker = true
        await store.prepareModelPicker()
        precondition(store.sessionID == nil && requests == ["_plaude/model_catalog"], "Opening the picker allocated a session")
        precondition(store.currentModelID == old)

        let selectedModel = store.models.first { $0.id == new }!
        await store.selectModel(.init(id: "removed", name: "Removed"))
        precondition(requests == ["_plaude/model_catalog"], "A stale row reached the native owner")
        await store.selectModel(selectedModel)
        precondition(store.sessionID == nil && store.currentModelID == old && store.showModelPicker &&
                     store.draft == "尚未发送的草稿" && store.modelCatalogError == RPCError.modelResolutionMessage)

        reject = false
        await store.selectModel(selectedModel)
        precondition(store.sessionID == "selected-session" && store.currentModelID == new && !store.showModelPicker &&
                     store.draft == "尚未发送的草稿" && store.modelCatalogError == nil)
        precondition(botSelections == [new])
        let savedModelKey = "preferredPiModel.Chat." + store.profile
        precondition(defaults.string(forKey: savedModelKey) == new)
        // A brand new AppStore sees the backend's old startup default, yet
        // must display and request the confirmed choice from the previous run.
        var resumedRequests: [String] = []
        var shouldReturnWrongModel = true
        let restartedTransport = ClawdSessionTransport(request: { method, params, _ in
            resumedRequests.append(method)
            switch method {
            case "_plaude/model_catalog":
                return .object(["currentModelId": .string(old), "availableModels": .array([
                    .object(["modelId": .string(old), "name": .string(old)])
                ])])
            case "session/new":
                precondition(params["_meta"]?["plaude"]["modelId"].string == new)
                let selected = shouldReturnWrongModel ? old : new
                return .object(["sessionId": .string("new-after-restart"), "models": catalog(selected),
                                "_meta": .object(["plaude": .object(["modelId": .string(selected)])])])
            default:
                throw RPCError("Unexpected restart method " + method)
            }
        }, notify: { _, _ in }, bridge: { _, _, _ in .null })
        let restartedIndex = index.deletingPathExtension().appendingPathExtension("restart.json")
        let restarted = AppStore(starting: false, defaults: defaults, sessionIndexURL: restartedIndex,
                                 companionTransport: restartedTransport)
        restarted.isConnected = true
        await restarted.prepareModelPicker()
        precondition(restarted.currentModelID == new && restarted.modelCatalogError == RPCError.modelResolutionMessage)
        await restarted.prepareSession()
        precondition(restarted.sessionID == nil && restarted.currentModelID == new
                     && defaults.string(forKey: savedModelKey) == new, "Fallback backend model replaced the user preference")
        shouldReturnWrongModel = false
        await restarted.prepareSession()
        precondition(restarted.sessionID == "new-after-restart" && restarted.currentModelID == new &&
                     resumedRequests == ["_plaude/model_catalog", "session/new", "session/new"])
        restarted.shutdown()
        try? FileManager.default.removeItem(at: restartedIndex)
        store.showModelPicker = true
        await store.prepareModelPicker()
        precondition(requests.last == "_plaude/model_catalog" && store.currentModelID == new)
        let previousModel = store.models.first { $0.id == old }!
        reject = true
        await store.selectModel(previousModel)
        precondition(store.currentModelID == new && store.showModelPicker && store.modelCatalogError == RPCError.modelResolutionMessage)
        reject = false
        omitConfirmation = true
        await store.selectModel(previousModel)
        precondition(store.currentModelID == new && store.showModelPicker && store.modelCatalogError != nil)
        omitConfirmation = false
        decline = true
        await store.selectModel(previousModel)
        precondition(store.currentModelID == new && store.showModelPicker && store.modelCatalogError == nil)
        precondition(botSelections == [new], "Unconfirmed choices changed the inherited Bot model")
        decline = false
        botSyncFails = true
        await store.selectModel(previousModel)
        precondition(store.currentModelID == old && store.showModelPicker && store.modelCatalogError != nil &&
                     defaults.string(forKey: "botPendingChatModel." + store.profile) == old)
        botSyncFails = false
        await store.selectModel(previousModel)
        precondition(store.currentModelID == old && store.sessionID == "selected-session" && !store.showModelPicker)
        precondition(defaults.string(forKey: "botPendingChatModel." + store.profile) == nil)
        precondition(defaults.string(forKey: savedModelKey) == old, "Later confirmed switch was not remembered")
        let beforeReapply = requests.count
        await store.selectModel(previousModel)
        precondition(Array(requests.dropFirst(beforeReapply)) == ["session/set_model", "_plaude/bot_model"] && store.currentModelID == old)

        changeScope = { store.sessionID = "different-session" }
        await store.selectModel(selectedModel)
        precondition(store.sessionID == "different-session" && store.currentModelID == old && !store.isLoading)
        precondition(botSelections == [new, old, old, old, new])
        precondition(store.draft == "尚未发送的草稿")
        let establishedKey = "botChatModelEstablished." + store.profile
        defaults.removeObject(forKey: establishedKey)
        store.sessionID = "selected-session"
        store.currentModelID = new
        let opened = SessionSummary(id: "selected-session", title: "Existing Chat", cwd: "/tmp", updatedAt: "")
        await store.openSession(opened)
        for _ in 0..<50 where !defaults.bool(forKey: establishedKey) { await Task.yield() }
        precondition(seededSelections == [new] && defaults.bool(forKey: establishedKey), "Restoring a pre-upgrade Chat did not seed the native preference")
        await store.openSession(opened)
        await Task.yield()
        precondition(seededSelections == [new], "Opening a Chat again re-seeded the established Bot preference")
        let beforeBot = requests
        store.mode = .bot; store.sessionID = nil
        await store.prepareModelPicker()
        await store.selectModel(selectedModel)
        precondition(store.sessionID == nil && requests == beforeBot, "The Chat picker allocated an unrelated session from Bot")
        print("PASS: Pi model catalog, confirmed choices, persistence across startup, unavailable pin and late receipts")
    }
}

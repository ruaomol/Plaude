import Foundation
import PiKit

extension AppStore {
    var customizationIntegrations: CustomizationIntegrationState { skillLibrary.integrations }

    /// Cancelling a view revokes only its uncommitted nonce and navigation.
    /// An already admitted native operation keeps its actual result.
    func cancelCustomizationIntegration() {
        let state = customizationIntegrations
        state.flowID = nil; state.trialPending = false
        if let token = state.transaction, !state.mutating {
            let owner = state.profileID, load = state.loader
            state.transaction = nil
            Task { _ = try? await load("customizations", ["profile":.string(owner),"action":.string("discard"),"transactionID":token["id"],"revision":token["revision"]],10) }
        }
        let confirmationID = state.confirmationID; state.confirmationID = nil
        if let id = confirmationID, confirmation?.id == id, !confirmationPending { cancelConfirmation(id:id.uuidString) }
        if !state.mutating { state.actionID = nil }
    }

    func openCustomizationDetail(_ id: String, form: String? = nil) async {
        let state = customizationIntegrations
        guard page == .customize, state.profileID == profile, !state.mutating, confirmation == nil else { return }
        cancelCustomizationIntegration()
        _ = await state.openDetail(id,form:form)
    }

    func submitCustomizationForm(_ text: String) async {
        guard text.utf8.count <= 128_000, let data = text.data(using:.utf8), let payload = try? JSONDecoder().decode(JSON.self,from:data) else { return }
        let state = customizationIntegrations
        guard !state.detailLoading, let id = state.detailID, payload["name"].string == id, let operation = state.formOperation,
              !payload["formID"].string.isEmpty, !payload["revision"].string.isEmpty,
              !state.detailData["form"]["id"].string.isEmpty,
              payload["formID"] == state.detailData["form"]["id"], payload["revision"] == state.detailData["revision"],
              case .object = payload["values"] else { return }
        await prepareCustomization(operation,id:id,values:payload["values"],formID:payload["formID"],revision:payload["revision"])
    }

    func performCustomization(_ action: String, id: String) async {
        let state = customizationIntegrations
        guard page == .customize, state.profileID == profile, let entry = state.entry(id), !state.mutating, state.actionID == nil, confirmation == nil else { return }
        switch action {
        case "entryDetails": await openCustomizationDetail(id)
        case "entryAdd", "entryConfigure":
            let operation = action == "entryAdd" ? "install" : "configure"
            guard action != "entryAdd" || entry["installed"] != .bool(true) else { return }
            guard await state.openDetail(id,form:operation) else { return }
            if state.detailData["form"]["fields"].array.isEmpty {
                state.closeForm()
                await prepareCustomization(operation,id:id,revision:state.detailData["revision"])
            }
        case "entryToggle":
            guard entry["canToggle"] != .bool(false) else { return }
            await prepareCustomization("toggle",id:id,enabled:entry["enabled"] != .bool(true))
        case "entryRemove": await prepareCustomization("remove",id:id)
        case "entryLogin": guard entry["authType"].string == "oauth" else { return }; await prepareCustomization("login",id:id)
        case "entryTest": await testCustomizationConnector(id)
        case "entryTry":
            guard state.kind == "plugin", entry["canTry"] == .bool(true) else { return }
            state.trialPending = true
            if entry["installed"] != .bool(true) { await prepareCustomization("install",id:id,trying:true) }
            else if entry["enabled"] != .bool(true) { await prepareCustomization("toggle",id:id,enabled:true,trying:true) }
            else { await prepareCustomizationChat(id) }
        default: break
        }
    }

    private func testCustomizationConnector(_ id:String) async {
        let state = customizationIntegrations, owner = profile, scope = customizationIntegrations.ownerKey
        guard state.kind == "connector" else { return }
        let flow = UUID(); state.flowID = flow
        state.actionID = id; state.detailError = nil; state.error = nil
        defer { if state.flowID == flow { state.actionID = nil } }
        do {
            let result = try await state.loader("customizations",["profile":.string(owner),"action":.string("connector_test"),"name":.string(id)],90)
            guard state.flowID == flow, state.ownerKey == scope, profile == owner, page == .customize else { return }
            if result["ok"] != .bool(true) { throw RPCError(result["error"].string.isEmpty ? "连接测试未通过" : result["error"].string) }
            state.recordConnectorTest(id,result:result)
            _ = await state.openDetail(id)
        } catch {
            if state.flowID == flow, state.ownerKey == scope { state.detailError = error.localizedDescription; state.error = error.localizedDescription }
        }
    }

    private func prepareCustomization(_ operation:String,id:String,values:JSON = .object([:]),enabled:Bool? = nil,
                                      formID:JSON = .null,revision:JSON = .null,trying:Bool = false) async {
        let state = customizationIntegrations, owner = profile, scope = customizationIntegrations.ownerKey
        guard page == .customize, state.profileID == owner, !state.mutating, state.actionID == nil,
              confirmation == nil, !showSettings, sessionDeletion.isEmpty else { return }
        let flow = UUID(); state.flowID = flow; state.actionID = id
        state.trialPending = trying; state.error = nil; state.detailError = nil
        let session = sessionID, initialDraft = draft, initialFiles = attachments.map(\.id)
        func current() -> Bool { !Task.isCancelled && state.flowID == flow && state.ownerKey == scope && profile == owner && page == .customize && !showSettings }
        var fields:[String:JSON] = ["profile":.string(owner),"action":.string("prepare"),"kind":.string(state.kind),"operation":.string(operation),"name":.string(id),"values":values]
        fields["sessionID"] = session.map(JSON.string) ?? .null
        if let enabled { fields["enabled"] = .bool(enabled) }
        if !formID.isNull { fields["formID"] = formID }; if !revision.isNull { fields["revision"] = revision }
        do {
            let prepared = try await state.loader("customizations",fields,60)
            let token = prepared["transaction"]
            guard !token["id"].string.isEmpty else { throw RPCError(prepared["error"].string.isEmpty ? "无法准备这个操作，请刷新后重试。" : prepared["error"].string) }
            guard current(), confirmation == nil else {
                _ = try? await state.loader("customizations",["profile":.string(owner),"action":.string("discard"),"transactionID":token["id"],"revision":token["revision"]],10)
                if state.flowID == flow { state.actionID = nil }; return
            }
            state.transaction = token
            let apply: @MainActor () async throws -> JSON = {
                guard current(), state.transaction?["id"] == token["id"] else { throw RPCError("这个操作已过期，请重新打开。") }
                state.mutating = true
                defer {
                    state.mutating = false; state.actionID = nil
                    self.skillsRevision += 1; state.cache.invalidate(profile:owner)
                    if !current() {
                        state.transaction = nil
                        Task { _ = try? await state.loader("customizations",["profile":.string(owner),"action":.string("discard"),"transactionID":token["id"],"revision":token["revision"]],10) }
                    }
                }
                do {
                    let result = try await state.loader("customizations",["profile":.string(owner),"action":.string("apply"),"transactionID":token["id"],"revision":token["revision"],"approved":.bool(true)],240)
                    guard result["ok"] == .bool(true) else { throw RPCError(result["error"].string.isEmpty ? "操作未完成，请重试。" : result["error"].string) }
                    guard current() else { return result }
                    if operation == "install" { self.playInterfaceCue(.installed) }
                    state.transaction = nil; state.merge(result["entry"],replacing:id); state.recordRuntime(result); state.closeForm()
                    return result
                } catch {
                    if current() {
                        state.transaction = nil; state.detailError = error.localizedDescription; state.error = error.localizedDescription
                        if self.confirmation?.id == state.confirmationID { self.confirmation = nil; self.confirmationError = nil }
                        state.confirmationID = nil
                    }
                    Task { _ = try? await state.loader("customizations",["profile":.string(owner),"action":.string("discard"),"transactionID":token["id"],"revision":token["revision"]],10) }
                    throw error
                }
            }
            let finish: @MainActor (JSON) -> Void = { result in
                guard current() else { return }
                state.confirmationID = nil
                let next = result["nextAction"]
                Task { @MainActor in
                    guard current() else { return }
                    if !next["operation"].string.isEmpty {
                        await self.prepareCustomization(next["operation"].string,id:next["name"].string,enabled:next["enabled"] == .bool(true),trying:trying)
                        return
                    }
                    await state.load(revision:self.skillsRevision,force:true)
                    guard current() else { return }
                    if trying, self.sessionID == session, self.draft == initialDraft, self.attachments.map(\.id) == initialFiles {
                        let target = result["entry"]["id"].string
                        await self.prepareCustomizationChat(target.isEmpty ? id : target)
                    } else if state.detailID != nil { _ = await state.openDetail(result["entry"]["id"].string.isEmpty ? id : result["entry"]["id"].string) }
                }
            }
            if prepared["requiresConsent"] == .bool(true) {
                var outcome:JSON = .null
                func readable(_ value:JSON) -> String {
                    if case .string(let text) = value { return text }
                    if case .array(let values) = value { return values.map(readable).filter { !$0.isEmpty }.joined(separator:", ") }
                    if case .object = value {
                        return [value["id"].string,value["name"].string,value["description"].string,value["package"].string,value["version"].string].filter { !$0.isEmpty }.joined(separator:" · ")
                    }
                    if case .number(let number) = value { return String(number) }
                    return ""
                }
                let permissions = token["capabilities"].array.map(readable).filter { !$0.isEmpty }.joined(separator:"\n")
                let settings = token["settings"].array.map { $0["name"].string + ": " + readable($0["value"]) }.joined(separator:"\n")
                let dependencies = readable(token["dependencies"])
                let review = [token["detail"].string,settings,dependencies.isEmpty ? "" : "Python: " + dependencies].filter { !$0.isEmpty }.joined(separator:"\n\n")
                var request = AppConfirmationRequest(title:token["title"].string,message:permissions,detail:review,
                    confirmLabel:operation == "remove" ? "移除" : "继续",destructive:operation == "remove",action:{ _ in outcome = try await apply() })
                request.onCancel = { [weak self] in self?.cancelCustomizationIntegration() }
                request.didComplete = { finish(outcome) }
                state.confirmationID = request.id; presentConfirmation(request)
            } else { let result = try await apply(); finish(result) }
        } catch {
            if current() { state.actionID = nil; state.detailError = error.localizedDescription; state.error = error.localizedDescription }
        }
    }

    private func prepareCustomizationChat(_ id:String) async {
        let state = customizationIntegrations, owner = profile, scope = customizationIntegrations.ownerKey
        guard page == .customize, !busy, !isSubmitting, !showSettings, confirmation == nil else { return }
        let flow = UUID(); state.flowID = flow
        let session = sessionID, initial = draft, files = attachments.map(\.id)
        guard await state.openDetail(id), state.flowID == flow, state.ownerKey == scope, profile == owner, page == .customize,
              !busy, !isSubmitting, !showSettings, confirmation == nil,
              sessionID == session, draft == initial, attachments.map(\.id) == files else { return }
        let names = state.detailData["entry"]["trySkills"].array.map(\.string).filter { !$0.isEmpty && $0.utf8.count < 500 && !$0.unicodeScalars.contains(where:CharacterSet.controlCharacters.contains) }
        guard state.detailData["entry"]["enabled"] == .bool(true), !names.isEmpty else { state.detailError = "这个插件没有可试用的已启用技能。"; return }
        let pending = sessionID == nil ? draft : ""
        let pendingInsertion = sessionID == nil ? artifactDraftInsertion : nil, pendingFiles = sessionID == nil ? attachments : []
        let pendingQuotes = sessionID == nil ? composerQuotes : []
        newConversation(.chat)
        guard sessionID == nil, mode == .chat, page == .conversation else { return }
        draft = "请使用「" + names.joined(separator:"、") + "」技能：" + (pending.isEmpty ? "" : "\n" + pending)
        artifactDraftInsertion = pendingInsertion?.followingEdit(from: pending, to: draft)
        attachments = pendingFiles; quoteDrafts[composerQuoteKey] = pendingQuotes; composerFocusRevision += 1
    }
}

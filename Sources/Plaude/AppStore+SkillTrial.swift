import Foundation
import PiKit

extension AppStore {
    typealias SkillTrialLoader = @Sendable (String, [String: JSON], TimeInterval) async throws -> JSON

    /// Revoke presentation/navigation only. A native installation already sent
    /// keeps its real outcome and invalidates the catalog when it completes.
    func cancelSkillTrial() {
        skillTrialRequest = nil
        skillTrialID = nil
        skillTrialError = nil
        skillTrialFailedID = nil
    }

    /// Pi has no temporary Hub installation. The discovery button explicitly
    /// offers adding an uninstalled skill before trying it. Native quarantine,
    /// scanning and installation stay in the Hub; no preview text is injected.
    /// Once exact native load-name ownership is confirmed, prepare a new Chat
    /// composer. The user supplies their task and sends it through normal Pi.
    @discardableResult
    func tryDiscoveredSkill(_ skill: MarketSkill, profile owner: String,
                            loader: SkillTrialLoader = { operation, fields, timeout in
                                try await DesktopBridge.call(operation, fields: fields, timeout: timeout)
                            }) async -> Bool {
        guard profile == owner, page == .customize, customizationDestination == "Skills",
              !skill.id.isEmpty, skill.id.utf8.count <= 2048, skillTrialID == nil,
              !busy, !isSubmitting, !showSettings, confirmation == nil else { return false }
        let key = owner + ":" + skill.id
        guard !skillTrialWorkers.contains(key) else { return false }
        let request = UUID(), session = sessionID, initialMode = mode, initialWorkspace = workspace
        let initialDraft = draft, initialAttachments = attachments.map(\.id)
        let initialQuotes = composerQuotes
        skillTrialRequest = request; skillTrialID = skill.id; skillTrialError = nil; skillTrialFailedID = nil
        skillTrialWorkers.insert(key)
        defer {
            skillTrialWorkers.remove(key)
            if skillTrialRequest == request {
                skillTrialRequest = nil; skillTrialID = nil
            }
        }
        func current() -> Bool {
            !Task.isCancelled && skillTrialRequest == request && profile == owner && page == .customize &&
            customizationDestination == "Skills" && sessionID == session && mode == initialMode && workspace == initialWorkspace &&
            draft == initialDraft && attachments.map(\.id) == initialAttachments &&
            composerQuotes == initialQuotes &&
            !busy && !isSubmitting && !showSettings && confirmation == nil
        }
        func fields(_ action: String, identifier: String? = nil) -> [String: JSON] {
            ["profile": .string(owner), "action": .string(action), "identifier": .string(identifier ?? skill.id)]
        }
        do {
            var readiness = try await loader("skills_market", fields("trial_ready"), 30)
            guard current() else { return false }
            if readiness["ready"] != .bool(true) {
                // A disabled, shadowed or otherwise unavailable installed skill
                // is a real failure; reinstalling would not establish ownership.
                guard readiness["installed"] == .bool(false) else {
                    throw RPCError(readiness["reason"].string.isEmpty ? "这个技能目前无法试用，请检查技能状态。" : readiness["reason"].string)
                }
                let installation = try await loader("skills_market", fields("install"), 240)
                if installation["success"] == .bool(true) {
                    // This is a global read-cache revision, not permission to
                    // navigate the current profile. An installation completed
                    // in a parked profile must be visible when it is reopened.
                    skillsRevision += 1
                    skillLibrary.catalogCache.invalidate(profile: owner)
                }
                guard current() else { return false }
                guard installation["success"] == .bool(true) else {
                    throw RPCError(installation["log"].string.isEmpty ? "技能未添加，请重试。" : installation["log"].string)
                }
                playInterfaceCue(.installed)
                let canonical = installation["identifier"].string
                readiness = try await loader("skills_market", fields("trial_ready", identifier: canonical.isEmpty ? nil : canonical), 30)
                guard current() else { return false }
            }
            let name = readiness["name"].string
            guard readiness["ready"] == .bool(true), !name.isEmpty, name.utf8.count <= 500,
                  !name.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw RPCError(readiness["reason"].string.isEmpty ? "无法读取已添加的技能，请刷新后重试。" : readiness["reason"].string)
            }
            let pending = sessionID == nil ? draft : ""
            let pendingInsertion = sessionID == nil ? artifactDraftInsertion : nil
            let pendingAttachments = sessionID == nil ? attachments : []
            let pendingQuotes = sessionID == nil ? composerQuotes : []
            newConversation(.chat)
            guard profile == owner, sessionID == nil, mode == .chat, page == .conversation else { return false }
            draft = "请使用「\(name)」技能：" + (pending.isEmpty ? "" : "\n" + pending)
            artifactDraftInsertion = pendingInsertion?.followingEdit(from: pending, to: draft)
            attachments = pendingAttachments
            quoteDrafts[composerQuoteKey] = pendingQuotes
            composerFocusRevision += 1
            return true
        } catch {
            guard current() else { return false }
            skillTrialError = error.localizedDescription
            skillTrialFailedID = skill.id
            return false
        }
    }
}

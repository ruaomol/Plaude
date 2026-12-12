import SwiftUI
import PiKit

/// Code-specific perched poses share the single workbench actor.
@MainActor enum CodeCompanionPose {
    static func role(store: AppStore, idleSince: Date, at date: Date, active: Bool) -> ClawdRole {

        if store.error != nil || !store.isConnected && !store.isConnecting { return .error }
        if !store.permissions.isEmpty { return .approval }
        if store.isConnecting || store.isSubmitting { return .thinking }
        if store.isRunning {
            if let tool = store.transcript.items.last(where: { $0.kind == .tool && $0.isToolPending }) {
                if ["write_file", "patch", "execute_code", "terminal"].contains(tool.toolName) { return .building }
                if tool.isSkill || ["read_file", "search_files", "web_extract"].contains(tool.toolName) { return .reading }
            }
            return store.transcript.items.last?.kind == .assistant ? .typing : .thinking
        }
        if let completed = store.lastCompletedAt, date.timeIntervalSince(completed) < 5 { return .happy }
        if !active || date.timeIntervalSince(idleSince) > 300 { return .sleeping }
        if !store.attachments.isEmpty || store.previewFile != nil || store.attachmentPreview != nil { return .reading }
        if store.draft.isEmpty && date.timeIntervalSince(idleSince) > 90 { return .dozing }
        return store.draft.isEmpty ? .welcome : .resting
    }
}

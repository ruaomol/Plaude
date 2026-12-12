import Foundation
import PiKit

/// Read-only view of AppStore's one conversation owner. A pane never owns a
/// second store, backend connection, request queue or permission transaction.
struct CodeConversationSnapshot {
    var sessionID: String?
    var sessionTitle: String
    var workspace: String
    var mode: WorkspaceMode
    var codeProvider: CodeProvider
    var transcript: Transcript
    var draft: String
    var isRunning: Bool
    var isSubmitting: Bool
    var isCancelling: Bool
    var isLoading: Bool
    var permissions: [PermissionRequest]
    var questions: [AppStore.PendingQuestion]
    var questionAnswers: [String: [String: String]]
    var toolPresentations: [String: JSON]
    var lastTurnUsage: TokenUsage?
    var turnStartedAt: Date?
    var lastCompletedAt: Date?
    var busy: Bool { isRunning || isSubmitting || isLoading }
}

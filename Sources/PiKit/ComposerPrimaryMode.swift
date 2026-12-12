import Foundation

/// Empty text opens a call; drafts, attachments and an active dictation remain
/// in the send path. A running reply always retains its stop action.
public enum ComposerPrimaryMode: Equatable, Sendable {
    case call, send, stop
    public static func resolve(running: Bool, text: String, hasAttachments: Bool = false, dictating: Bool = false, answering: Bool = false) -> Self {
        if running { return .stop }
        return text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && !hasAttachments && !dictating && !answering ? .call : .send
    }
}

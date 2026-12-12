import Foundation
import PiKit

/// A presentation receipt. Conversation data and selected files remain in
/// AppStore; this value only rejects callbacks from a retired preview view.
struct ArtifactPreviewIdentity: Equatable {
    let profile: String
    let mode: WorkspaceMode
    let session: String?
    let room: String?
    let revision: String
    let presentation: UInt64
}

extension AppStore {
    func artifactPreviewIdentity(for file: LocalArtifact) -> ArtifactPreviewIdentity {
        .init(profile: profile, mode: mode, session: sessionID, room: botRoomID,
              revision: file.revision, presentation: artifactPreviewRevision)
    }
    func isArtifactPreviewCurrent(_ identity: ArtifactPreviewIdentity) -> Bool {
        page == .conversation && identity.profile == profile && identity.mode == mode && identity.session == sessionID &&
        identity.room == botRoomID && identity.revision == previewFile?.revision &&
        identity.presentation == artifactPreviewRevision
    }
    func closeArtifactPreview(_ identity: ArtifactPreviewIdentity) {
        guard isArtifactPreviewCurrent(identity) else { return }
        resetArtifactPreview()
    }
    func resetArtifactPreview() {
        if previewFile != nil { previewFile = nil }
        if previewExpanded { previewExpanded = false }
        if showArtifacts { showArtifacts = false }
        if codeExpandedPane == "preview" { codeExpandedPane = nil }
    }
}

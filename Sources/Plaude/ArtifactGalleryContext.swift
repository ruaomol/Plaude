import Foundation
import PiKit

/// One visit to the shared gallery, bound to the actual composer that opened it.
/// A file's format never chooses a chat mode or a Bot on the user's behalf.
struct ArtifactGalleryContext: Equatable {
    let id = UUID().uuidString
    let profile: String
    let mode: WorkspaceMode
    let session: String?
    let room: String?
    let workspace: String
    let botHome: Bool
    let homeTarget: BotHomeTarget?
    let targetRevision: String?
}

struct ArtifactFileIdentity: Equatable {
    let revision: String
    let device: UInt64
    let inode: UInt64
    init?(_ file: LocalArtifact) {
        guard let current = LocalArtifact(url: file.url), current.revision == file.revision,
              let values = try? FileManager.default.attributesOfItem(atPath: file.url.path),
              values[.type] as? FileAttributeType == .typeRegular,
              let device = values[.systemNumber] as? NSNumber,
              let inode = values[.systemFileNumber] as? NSNumber else { return nil }
        self.revision = current.revision; self.device = device.uint64Value; self.inode = inode.uint64Value
    }
}

struct ArtifactFileAction: Decodable {
    let id: String
    let revision: String
    static func decode(_ value: String) -> Self? {
        guard value.utf8.count <= 12_000, let data = value.data(using: .utf8),
              let result = try? JSONDecoder().decode(Self.self, from: data),
              !result.id.isEmpty, !result.revision.isEmpty else { return nil }
        return result
    }
}

extension AppStore {
    func captureArtifactGallery() -> ArtifactGalleryContext {
        let home = mode == .bot && activeBot == nil && activeBotRoom == nil
        if home { prepareBotHome() }
        return ArtifactGalleryContext(profile: profile, mode: mode, session: sessionID, room: activeBotRoom?.id,
            workspace: workspace, botHome: home, homeTarget: home ? botHomeTarget : nil,
            targetRevision: home ? (botHomeRoom?.revision ?? botHomeRecipient?.revision) : (activeBotRoom?.revision ?? activeBot?.revision))
    }
    func isCurrentArtifactGallery(_ context: ArtifactGalleryContext) -> Bool {
        guard page == .artifacts, artifactGalleryContext == context, profile == context.profile,
              mode == context.mode, sessionID == context.session, botRoomID == context.room,
              workspace == context.workspace else { return false }
        if context.mode == .bot {
            if context.botHome {
                guard activeBot == nil && activeBotRoom == nil, botHomeTarget == context.homeTarget, botHomeStep == .welcome else { return false }
                switch botHomeTarget {
                case .automatic: return true
                case .coworker:
                    guard let bot = botHomeRecipient else { return false }
                    return bot.revision == context.targetRevision && !bot.creating && !bot.clearing && bot.readError.isEmpty
                case .room: return botHomeRoom?.revision == context.targetRevision && botHomeRoom != nil
                }
            }
            if let room = activeBotRoom { return room.revision == context.targetRevision }
            guard let bot = activeBot else { return false }
            return bot.revision == context.targetRevision && !bot.creating && !bot.clearing && bot.readError.isEmpty
        }
        return true
    }
    var artifactDraftAvailable: Bool {
        guard let context = artifactGalleryContext, isCurrentArtifactGallery(context) else { return false }
        return !isStarting && !isConnecting && !isLoading && !isSubmitting && !libraryWorking &&
            !showSettings && !showSearch && attachmentPreview == nil && accountSheet == nil &&
            !showModelCLI && cliRequest == nil && !hasBlockingDialog && activeQuestionPayload == nil && questions.isEmpty &&
            (context.mode != .bot || !botWorking && !botSetupOpening)
    }
}

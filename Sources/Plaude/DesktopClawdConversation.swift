import Foundation
import PiKit

struct ClawdConversation: Identifiable {
    let id: String
    let title: String
    let mode: WorkspaceMode
    let workspace: String
    let activity: DesktopClawdActivity
    let running: Bool
    let permissions: [PermissionRequest]
    let question: String?
    let reply: String
    let lastUser: String
    var replyID = ""
    var turnID = ""
    var questionRequest: UserQuestionRequest?
    var cancelled = false
    var deliverables: [LocalArtifact] = []
    var deliveryReady = false
    /// Ephemeral provenance: restored history and main-window turns never speak.
    var companionTurnID = ""
    var cancelling = false
    var contactAt: Date?
    var expressionCues:[CompanionExpressionCue]=[]
    var hasImageGeneration = false
    var bilingualReply: CompanionBilingualReply?
    var ownsReply: Bool { !turnID.isEmpty && companionTurnID == turnID }
    static let newChatID = "__clawd_new_chat__"
    static var newChat: Self { .init(id:newChatID,title:"新对话",mode:.chat,workspace:"",activity:.init(sessionID:newChatID,phase:.idle),running:false,permissions:[],question:nil,reply:"",lastUser:"") }
}

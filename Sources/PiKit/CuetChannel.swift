import Foundation

/// The regular Pi session, policy and transcript remain in ACPClient. Only
/// interactive Duet channels receive the additional in-process tool catalog.
@MainActor public protocol CuetChannel: AnyObject {
    var channelTools: String { get }
    func beginChannelTurn(session: String, owner: UUID, intent: String) -> String
    func executeChannelTool(owner: UUID, name: String, arguments: JSON, valid: @escaping () -> Bool) async -> JSON
    func endChannelTurn(owner: UUID, aborted: Bool)
}

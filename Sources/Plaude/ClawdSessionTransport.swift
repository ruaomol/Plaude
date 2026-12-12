import Foundation
import PiKit

/// The existing ACP/desktop bridge with a deterministic transport for integration checks.
/// Production uses AppStore's one shared ACPClient.
struct ClawdSessionTransport {
    var request: (String,[String:JSON],TimeInterval) async throws -> JSON
    var notify: (String,[String:JSON]) throws -> Void
    var bridge: (String,String,[String:JSON]) async throws -> JSON
}

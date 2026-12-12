import Foundation
import PiKit

/// Deletion is acknowledged only after the backend's existence check agrees.
/// The native integration fixture supplies an isolated library in memory.
struct SessionLibraryTransport {
    var delete:(String) async throws -> Void
    var exists:(String) async throws -> Bool
    var list:(([String:JSON]) async throws -> JSON)? = nil
}

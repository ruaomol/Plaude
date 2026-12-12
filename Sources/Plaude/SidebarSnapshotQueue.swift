/// One visual snapshot can be in flight per WebKit document. While it is
/// running, keep one request to re-project the current native state.
struct SidebarSnapshotQueue {
    private(set) var generation: UInt64 = 0
    private var ready = false
    private var sending = false
    private var deferred: Bool?

    mutating func beginDocument() {
        generation &+= 1
        ready = false
        sending = false
        deferred = nil
    }

    mutating func documentReady() { ready = true }

    mutating func canProject(force: Bool) -> Bool {
        guard ready else { return false }
        guard !sending else {
            deferred = force || deferred == true
            return false
        }
        return true
    }

    mutating func beginSend() -> UInt64 {
        sending = true
        return generation
    }

    mutating func completeSend() -> Bool? {
        sending = false
        let refresh = deferred
        deferred = nil
        return refresh
    }
}

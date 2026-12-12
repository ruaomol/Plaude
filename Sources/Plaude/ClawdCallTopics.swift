import Foundation

/// Admission only. Topics use the existing ACP call session and Eidolon's
/// original queue/interrupt rules; there is no ordinary-chat scheduler.
struct ClawdCallTopics {
    private var due=Double.infinity
    private var awaitingUser=false
    private var delay=16.0
    mutating func reset(at time:Double,delay:Double=Double.random(in:14...22)) {
        self.delay=delay;due=time+delay;awaitingUser=false
    }
    mutating func userSpoke(at time:Double) {
        awaitingUser=false;due=time+delay
    }
    /// The model has left the floor to the user. No timer should turn that
    /// choice into another prompt; actual user input opens the floor again.
    mutating func leaveSpace() {
        awaitingUser=true;due = .infinity
    }
    mutating func take(at time:Double,idle:Bool,enabled:Bool)->Bool {
        guard idle,enabled else { due=time+delay;return false }
        guard !awaitingUser,time>=due else { return false }
        awaitingUser=true
        return true
    }
}

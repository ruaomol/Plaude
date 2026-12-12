import Foundation

/// Leave a conversational beat and reading time before taking the floor.
/// The controller additionally requires no capture, typing, generation,
/// playback, queued user turn or policy command in flight.
enum ClawdCallReportGate {
    static func canReport(lastInput:Date,lastReply:Date,now:Date = .now)->Bool {
        now.timeIntervalSince(lastInput)>=1.4 && now.timeIntervalSince(lastReply)>=3.0
    }
}

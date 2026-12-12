import AppKit
import PiKit
@testable import Plaude

@main struct CompanionSpeechChecks {
    @MainActor static func main() async throws {
        let presentation = ClawdCompanionPresentation()
        var opened = 0
        presentation.onShow = { _ in opened += 1 }
        presentation.show(pin: true)
        presentation.submitted(after: "old")

        func speech(_ turn: String, _ text: String, running: Bool = false) -> ClawdCompanionPresentation.Speech {
            .init(turnID: turn, text: text, hasImage: false, running: running, speed: 2)
        }
        presentation.receiveSpeech(speech("old", "旧消息"))
        precondition(presentation.speech == nil, "A submitted draft replayed the previous turn")

        presentation.receiveSpeech(speech("authored", "回复", running: true))
        let arrival = presentation.arrival
        presentation.receiveSpeech(speech("authored", "回复继续", running: true))
        precondition(presentation.speech?.text == "回复继续" && presentation.arrival == arrival,
                     "Streaming content replayed the arrival animation")
        try await Task.sleep(for: .seconds(1))
        precondition(presentation.visible && presentation.speech?.turnID == "authored", "A streamed reply expired before it settled")

        presentation.setActorMoving(true)
        presentation.receiveSpeech(speech("authored", "回复完成"))
        presentation.setReplyBusy(true)
        presentation.retained = true
        presentation.showDecision()
        precondition(presentation.lens == .reply && presentation.speech?.turnID == "authored" && opened == 1,
                     "A decision replaced the reply or reopened the editor")
        presentation.retained = false
        try await Task.sleep(for: .seconds(1))
        precondition(presentation.speech?.turnID == "authored" && presentation.arrival == arrival,
                     "Movement or task output interrupted the reply")

        let rect = CGRect(x: 100, y: 100, width: 200, height: 120)
        presentation.observeCursor(.zero, in: rect)
        presentation.observeCursor(CGPoint(x: 130, y: 130), in: rect)
        presentation.setActorMoving(false)
        precondition(presentation.pointerHolding, "Actual pointer entry failed to keep the reply")
        try await Task.sleep(for: .seconds(1))
        precondition(presentation.speech?.turnID == "authored", "The reply expired while hovered")
        presentation.observeCursor(.zero, in: rect)
        try await Task.sleep(for: .seconds(1))
        precondition(presentation.speech?.turnID == "authored", "A task waiting for first text replaced the visible reply")
        presentation.receiveSpeech(speech("task-report", "任务完成"))
        try await waitFor("queued speech") { presentation.speech?.turnID == "task-report" }
        precondition(presentation.arrival.revision == arrival.revision + 1)
        presentation.setReplyBusy(false)
        try await waitFor("automatic collapse") { !presentation.visible }

        presentation.show(pin: true)
        presentation.submitted()
        presentation.setReplyBusy(true)
        presentation.receiveSpeech(speech("coalesced", "回复", running: true))
        presentation.pin()
        presentation.receiveSpeech(speech("next", "后续", running: true))
        precondition(presentation.speech?.turnID == "coalesced" && presentation.speech?.running == false,
                     "A coalesced turn transition kept the old turn streaming or replaced it")
        try await Task.sleep(for: .seconds(1))
        precondition(presentation.pinned && presentation.speech?.turnID == "coalesced", "A queued turn preempted a pinned reply")
        presentation.advanceIdle(seconds: 0.01)
        try await waitFor("queued stream after release of pin") { presentation.speech?.turnID == "next" }
        precondition(presentation.speech?.running == true)
        presentation.collapse()

        let authored = TranscriptItem(id: "authored", kind: .user, text: "用户输入")
        let start = TranscriptItem(id: "first", kind: .assistant, text: "回复开头")
        let activity = TranscriptItem(id: "activity", kind: .tool, title: "read_file")
        let image = TranscriptItem(id: "image", kind: .tool, title: "image_generate")
        let finish = TranscriptItem(id: "end", kind: .assistant, text: "回复结束")
        let report = TranscriptItem(id: "task-report", kind: .notice, input: .object(["companionEvent": .bool(true)]))
        let next = TranscriptItem(id: "next", kind: .assistant, text: "任务完成")
        let transcript = [authored, start, activity, image, finish, report, next]
        let held = ClawdCompanionTranscript.compactItems(in: transcript, turnID: authored.id)
        precondition(held.map(\.id) == [start.id, image.id, finish.id], "Compact rendering omitted a reply segment or substituted activity")
        precondition(ClawdCompanionTranscript.compactItems(in: transcript, turnID: report.id).map(\.id) == [next.id])
        precondition(ClawdCompanionTranscript.compactItems(in: transcript, turnID: "unknown").isEmpty)
        print("PASS CompanionSpeech: stable turn, streaming, queued activity, decision, motion, physical hover, and compact transcript")
    }

    @MainActor private static func waitFor(_ label: String, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw RPCError("Timed out: " + label)
    }
}

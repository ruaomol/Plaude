import AppKit
import PiKit
@testable import Plaude

@main enum CuetPerchoUI {
    @MainActor static func main() throws {
        let id = UUID().uuidString
        func job(_ status: String, kind: String = "dot", cuet: Bool = true,
                 session: String = "fixture-session", cron: String = "") throws -> PotsJob {
            guard let row = PotsJob(.object([
                "id": .string(id), "kind": .string(kind), "target": .string("design"),
                "title": .string("Landing page"), "status": .string(status), "session": .string(session),
                "cron": .string(cron), "at": .number(0), "run": .number(1), "fromCuet": .bool(cuet)
            ])) else { throw RPCError("Invalid fixture job") }
            return row
        }
        for phase in ["scheduled", "starting", "offered", "running"] {
            guard CuetJobAmendButton.Mode.resolve(try job(phase)) == .amend else {
                throw RPCError("Cannot amend eligible original job: " + phase)
            }
        }
        for phase in ["done", "review", "failed", "cancelled"] {
            guard CuetJobAmendButton.Mode.resolve(try job(phase)) == .resume else {
                throw RPCError("Cannot continue eligible settled job: " + phase)
            }
        }
        for ineligible in [
            try job("done", session: ""),
            try job("running", kind: "bot"),
            try job("scheduled", cron: "0 * * * *"),
            try job("running", cuet: false),
            try job("unknown")
        ] {
            guard CuetJobAmendButton.Mode.resolve(ineligible) == nil else {
                throw RPCError("The wrong job exposed a follow-up action: " + ineligible.status)
            }
        }
        print("PASS original task follow-up and continuation UI mode excludes unrelated, recurring, and missing-session jobs")
    }
}

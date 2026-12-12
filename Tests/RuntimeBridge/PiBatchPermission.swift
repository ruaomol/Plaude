// Compile with JSON.swift, PiDialog.swift and PermissionChoice.swift.
import Foundation

@main struct PiBatchPermissionCheck {
    static func main() throws {
        let choices: [JSON] = [.string("allow_once"), .string("allow_batch"), .string("reject_once")]
        let request: JSON = .object(["method": .string("select"), "id": .string("request-17"),
            "title": .string(#"plaude-batch-v1:{"name":"write","scope":"create","input":{"path":"notes/report.md","content":"test"}}"#),
            "options": .array(choices)])
        guard let dialog = PiDialog(request, session: "owning-session"), dialog.confirmation,
              dialog.id == .string("request-17"), dialog.params["sessionId"] == .string("owning-session"),
              dialog.params["toolCall"]["rawInput"]["path"] == .string("notes/report.md") else {
            throw RPCError("Batch did not reach the approval surface")
        }
        let visible = dialog.params["options"].array.map(PermissionChoice.init)
        guard visible.map({ $0.id }) == ["allow_once","allow_batch","reject_once"],
              visible[1].kind == "allow_always", visible[1].label == "本轮允许此目录全部小文档新建",
              visible[2].rejects else { throw RPCError("Wrong native batch choices") }
        for choice in visible {
            let reply = try dialog.reply(option: choice.id, result: nil)
            guard reply == ["value":.string(choice.id)] else { throw RPCError("Lost Pi option ID") }
        }
        guard (try? dialog.reply(option: "allow_always", result: nil)) == nil else { throw RPCError("Accepted fabricated ID") }
        let ordinary: JSON = .object(["method":.string("confirm"),"id":.string("ordinary"),"title":.string("Confirm")])
        guard let plain = PiDialog(ordinary,session:"owning-session"),
              (try? plain.reply(option: "allow_batch",result:nil)) == nil else { throw RPCError("Leaked batch grant") }
        print("PASS: native Pi batch label, approval surface, original IDs and rejection of stale options")
    }
}

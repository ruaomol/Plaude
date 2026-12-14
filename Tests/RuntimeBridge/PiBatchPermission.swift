// Compile with JSON.swift, PiDialog.swift and PermissionChoice.swift.
import Foundation

@main struct PiBatchPermissionCheck {
    static func main() throws {
        precondition(ApprovalMode.interactiveDefault(duet: true) == .off)
        precondition(ApprovalMode.interactiveDefault(duet: false) == .smart)
        precondition(ApprovalMode.interactiveDefault(duet: true, chosen: .manual) == .manual)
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
        let repeatChoice = JSON.object(["method": .string("select"), "id": .string("request-18"),
            "title": .string(#"plaude-repeat-command-v1:{"input":{"command":"printf test"}}"#),
            "options": .array([.string("allow_once"), .string("allow_repeat"), .string("reject_once")])])
        guard let repeatDialog = PiDialog(repeatChoice, session: "owning-session"), repeatDialog.confirmation,
              repeatDialog.params["toolCall"]["rawInput"]["command"] == .string("printf test"),
              repeatDialog.params["options"].array.map(PermissionChoice.init)[1].label == "本轮允许重复运行此命令",
              try repeatDialog.reply(option: "allow_repeat", result: nil) == ["value": .string("allow_repeat")],
              (try? repeatDialog.reply(option: "allow_batch", result: nil)) == nil,
              (try? plain.reply(option: "allow_repeat", result: nil)) == nil else {
            throw RPCError("Exact-repeat option escaped its original request")
        }
        print("PASS: native Pi batch label, approval surface, original IDs and rejection of stale options")
    }
}

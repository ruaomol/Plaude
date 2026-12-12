import Foundation
import PiKit

/// A view of an actual Pi tool call. Queue acknowledgement never means
/// that the recipient finished its task; only the native delivery can say so.
enum BotCollaborationPresentation {
    static func avatar(_ bot: BotCoworker) -> JSON {
        .object(["id": .string(bot.id), "name": .string(bot.name), "avatarShape": .string(bot.avatarShape), "avatarColor": .string(bot.avatarColor)])
    }
    static func incoming(_ item: TranscriptItem, recipient: BotCoworker, roster: [BotCoworker], links: [JSON]) -> JSON? {
        guard item.kind == .user, let wire = item.botIncomingDelivery,
              let sender = roster.first(where: { $0.id == wire["senderID"].string && $0.id != recipient.id && !$0.sessionID.isEmpty }) else { return nil }
        let delivery = wire["deliveryID"].string
        guard BotPrivateExchangeSelection.validDeliveryID(delivery), item.id == "user:bot:" + delivery else { return nil }
        let related = links.filter { $0["id"].string == delivery }
        guard related.count <= 1, related.allSatisfy({ $0["sourceID"].string == sender.id && $0["targetID"].string == recipient.id && $0["kind"].string == "message" }) else { return nil }
        let link = related.first
        let status = link?["status"].string ?? ""
        let phase: String
        switch status {
        case "queued": phase = "queued"
        case "claimed": phase = "working"
        case "settled": phase = link?["hasReply"] == .bool(true) ? "replied" : "settled"
        case "failed", "cancelled": phase = status
        case "ambiguous", "indeterminate": phase = "needsReview"
        default: phase = "received"
        }
        return .object(["type": .string("bot_collaboration"), "action": .string("message"), "privateMessage": .bool(true),
                        "incoming": .bool(true), "exchangeAvailable": .bool(true), "exchangePeerID": .string(sender.id),
                        "deliveryID": .string(delivery), "sender": avatar(sender), "members": .array([avatar(recipient)]),
                        "phase": .string(phase), "label": .string("收到同事私信")])
    }
    static func widget(_ item: TranscriptItem, bots: [BotCoworker], source: String?, links: [JSON]) -> JSON? {
        guard !bots.isEmpty, source != nil, item.kind == .tool, let (name, input) = invocation(item) else { return nil }
        let action = name == "message_agent" ? "message" : input["action"].string
        guard ["create", "update", "group", "message", "delete", "clear", "memory"].contains(action) else { return nil }
        let output = receipt(item, tool: name, action: action)
        let privateMessage = name == "message_agent"
        let roomMessage = name == "bot_team" && (action == "message" || action == "group" && !input["room_id"].isNull)
        let deliveryID = output["deliveryID"].string
        let delivery = links.first { $0["id"].string == deliveryID && !deliveryID.isEmpty && $0["sourceID"].string == source }
        let target = input[name == "message_agent" ? "target" : "bot_id"].string.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let stableTarget = delivery?["targetID"].string ?? output["botID"].string
        var members = stableTarget.isEmpty ? bots.filter { $0.id == target } : bots.filter { $0.id == stableTarget }
        if stableTarget.isEmpty, members.isEmpty, !target.isEmpty {
            let named = bots.filter { $0.name == target }
            if named.count == 1 { members = named }
        }
        if action == "group", !roomMessage { members = input["member_ids"].array.compactMap { id in bots.first { $0.id == id.string } } }
        let deliveryStatus = delivery?["status"].string ?? output["status"].string
        let uncertain = ["ambiguous", "indeterminate"].contains(deliveryStatus)
        let nativeAccepted = ["queued", "claimed", "settled"].contains(delivery?["status"].string ?? "")
        let failed = ["failed", "cancelled"].contains(deliveryStatus) || !uncertain && !nativeAccepted && (item.status == "failed" || output["failed"] == .bool(true))
        // A real ACK owns the post-send label, even when its transient receipt
        // has aged out of the animation snapshot. Completed stays separate.
        let verified: Bool
        if roomMessage {
            verified = !output["eventID"].string.isEmpty && !output["eventRoomID"].string.isEmpty && output["eventRoomID"] == input["room_id"]
        } else {
            switch action {
            case "message": verified = !deliveryID.isEmpty && ["queued", "claimed", "settled"].contains(deliveryStatus)
            case "create", "update": verified = !output["botID"].string.isEmpty && output["creating"] != .bool(true)
            case "group": verified = !output["roomID"].string.isEmpty
            default: verified = output["verified"] == .bool(true)
            }
        }
        let acknowledged = !item.isToolPending && !failed && !uncertain && verified
        let received = acknowledged && deliveryStatus == "settled" && delivery?["hasReply"] == .bool(true)
        let phase: String
        if deliveryStatus == "cancelled" { phase = "cancelled" }
        else if failed { phase = "failed" }
        else if uncertain { phase = "needsReview" }
        else if received { phase = "replied" }
        else if acknowledged, deliveryStatus == "settled" { phase = "settled" }
        else if acknowledged, deliveryStatus == "claimed" { phase = "working" }
        else if acknowledged { phase = "queued" }
        else if item.isToolPending { phase = "pending" }
        else { phase = "unverified" }
        let labels: [String: (String, String)] = [
            "create": ("正在创建同事", "已创建同事"), "update": ("正在更新同事", "已更新同事"),
            "group": ("正在创建群聊", "已创建群聊"), "message": ("正在联系同事", "已发消息给"),
            "delete": ("正在删除同事", "已删除同事"), "clear": ("正在清空同事数据", "已清空同事数据"),
            "memory": ("正在整理同事记忆", "已读取同事记忆")]
        let pair = roomMessage ? ("正在向群聊发送", "已发消息到群聊") : labels[action]!
        let label: String
        if failed { label = "同事操作未完成" }
        else if received { label = "已收到同事回复" }
        else if privateMessage, phase == "settled" { label = "已完成" }
        else if acknowledged, deliveryStatus == "claimed" { label = "同事正在处理" }
        else if acknowledged, action == "group", !roomMessage, output["reused"] == .bool(true) { label = "群聊已就绪" }
        else if acknowledged { label = pair.1 }
        else if item.isToolPending { label = pair.0 }
        else { label = uncertain ? "同事操作待核验" : "未收到同事操作回执" }
        let owner = bots.first { $0.id == source }
        let actor = members.first ?? owner
        let actorRow = action == "create" && members.isEmpty ? JSON.object(["avatarShape": input["avatar_shape"], "avatarColor": input["avatar_color"]]) : actor.map(avatar) ?? .null
        let receiptID = roomMessage ? output["eventID"].string : deliveryID
        let exchangeAvailable = privateMessage && BotPrivateExchangeSelection.validDeliveryID(deliveryID) && owner != nil && members.count == 1
            && members.first?.id != owner?.id && (delivery != nil || acknowledged)
        return .object(["type": .string("bot_collaboration"), "action": .string(roomMessage ? "message" : action), "label": .string(label),
            "pending": .bool(item.isToolPending), "failed": .bool(failed), "ambiguous": .bool(uncertain), "acknowledged": .bool(acknowledged),
            "state": .string(failed ? "error" : item.isToolPending ? action == "create" ? "spawning" : "sending" : received ? "receiving" : "idle"),
            "members": .array(members.map(avatar)), "actor": actorRow,
            "sender": owner.map(avatar) ?? .null, "phase": .string(phase), "privateMessage": .bool(privateMessage),
            "exchangeAvailable": .bool(exchangeAvailable),
            "name": .string(members.isEmpty ? input["name"].string : ""), "deliveryID": .string(deliveryID),
            "receiptID": .string(receiptID.isEmpty ? "" : (roomMessage ? "room:" : "delivery:") + receiptID)])
    }
    private static func receipt(_ item: TranscriptItem, tool: String, action: String) -> JSON {
        if let receipt = item.botToolReceipt, receipt["tool"].string == tool, receipt["action"].string == action {
            return receipt
        }
        // Older snapshots and direct JSON tool completions can still carry
        // an unformatted result. Localized Markdown never becomes a verdict.
        let raw = result(item)
        let event = raw["event"]
        let accepted = raw["accepted"] == .bool(true) && event["kind"].string == "message.user"
        return .object([
            "failed": .bool(raw["success"] == .bool(false) || !raw["error"].string.isEmpty),
            "status": raw["status"], "deliveryID": raw["delivery_id"], "botID": raw["bot"]["id"],
            "creating": raw["bot"]["creating"], "roomID": raw["room"]["id"], "reused": raw["room"]["reused"],
            "verified": action == "memory" ? .bool(!raw["memory"].isNull) : raw["cleanup"]["verified"],
            "eventID": accepted ? event["event_id"] : .null, "eventRoomID": accepted ? event["room_id"] : .null
        ])
    }
    // Pi deferred dispatch retains the outer ACP call ID/title while a
    // single calls[] entry invokes the actual local tool. Normalize only this
    // display projection, retaining the original receipt and execution IDs.
    private static func invocation(_ item: TranscriptItem) -> (String, JSON)? {
        func decoded(_ value: JSON) -> JSON {
            guard case .string(let text) = value, let data = text.data(using: .utf8),
                  let parsed = try? JSONDecoder().decode(JSON.self, from: data) else { return value }
            return parsed
        }
        let input = decoded(item.input)
        if ["bot_team", "message_agent"].contains(item.toolName) { return (item.toolName, input) }
        guard item.toolName == "tool_call" else { return nil }
        let raw = decoded(input["calls"])
        let entries: [JSON]
        if raw.isNull { entries = [input] }
        else if case .object = raw { entries = [raw] }
        else { entries = raw.array }
        guard entries.count == 1 else { return nil }
        let name = entries[0]["name"].string.trimmingCharacters(in: .whitespacesAndNewlines)
        let arguments = decoded(entries[0]["arguments"])
        guard ["bot_team", "message_agent"].contains(name), case .object = arguments else { return nil }
        return (name, arguments)
    }
    private static func result(_ item: TranscriptItem) -> JSON {
        let candidates = [item.text] + item.content.map { block in
            block["content"]["text"].string.isEmpty ? block["text"].string : block["content"]["text"].string
        }
        for text in candidates {
            guard let data = text.data(using: .utf8), let value = try? JSONDecoder().decode(JSON.self, from: data), case .object = value else { continue }
            return value
        }
        return .null
    }
}

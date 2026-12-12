import Foundation
import PiKit

struct BotPrivateExchangeEntry: Equatable, Identifiable {
    let id: String
    let deliveryID: String
    let speakerID: String
    let text: String
    let at: Date

    init?(_ value: JSON, participantIDs: Set<String>) {
        let id = value["id"].string, delivery = value["deliveryID"].string
        let speaker = value["speakerID"].string, text = value["text"].string
        guard !id.isEmpty, BotPrivateExchangeSelection.validDeliveryID(delivery), participantIDs.contains(speaker),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              case .number(let millis) = value["atMs"], millis.isFinite, millis > 0 else { return nil }
        self.id = id; deliveryID = delivery; speakerID = speaker; self.text = text
        at = Date(timeIntervalSince1970: millis / 1000)
    }
}

struct BotPrivateExchangeSelection: Equatable, Identifiable {
    enum State: Equatable { case loading, loaded, unavailable }

    enum Phase: Equatable {
        case queued, working, replied, failed, cancelled, needsReview

        var label: String {
            switch self {
            case .queued: "已排队"
            case .working: "正在处理"
            case .replied: "已回复"
            case .failed: "失败"
            case .cancelled: "已取消"
            case .needsReview: "需要核对执行结果"
            }
        }

        var active: Bool { self == .queued || self == .working }

        init?(status: String) {
            switch status {
            case "queued": self = .queued
            case "claimed", "running": self = .working
            case "settled": self = .replied
            case "failed": self = .failed
            case "cancelled": self = .cancelled
            case "ambiguous", "indeterminate": self = .needsReview
            default: return nil
            }
        }
    }

    let id = UUID()
    let deliveryID: String
    let source: BotCoworker
    let peer: BotCoworker
    let viewerID: String
    var entries: [BotPrivateExchangeEntry] = []
    var state: State = .loading
    var phase: Phase?

    static func validDeliveryID(_ id: String) -> Bool {
        (32...64).contains(id.utf8.count) && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

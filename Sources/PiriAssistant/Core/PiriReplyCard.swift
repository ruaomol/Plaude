import Foundation

/// Presentation data supplied by tools that actually ran in the current turn.
enum PiriReplyCard: Codable, Equatable, Sendable {
    case weather(Weather)
    case files(Files)
    case calculation(Calculation)
    case schedule(Schedule)
    case mailCalendarChange(PiriMailCalendarChange)
    case action(Action)
    case handoff(Handoff)
    case link(URL)
    case worldTime(PiriWorldTimeReply)
    case definition(PiriDefinitionReply)

    struct Files: Codable, Equatable, Sendable {
        struct Item: Codable, Equatable, Sendable, Identifiable {
            let url: URL
            let isDirectory: Bool

            var id: URL { url }
        }

        let title: String
        let detail: String
        let items: [Item]
        var hasMore = false
    }

    struct Calculation: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Equatable, Sendable {
            case arithmetic, conversion

            var title: String { self == .arithmetic ? "计算结果" : "单位换算" }
            var symbol: String { self == .arithmetic ? "plus.forwardslash.minus" : "arrow.left.arrow.right" }
        }

        let kind: Kind
        let input: String
        let output: String

        var equation: String { "\(input) = \(output)" }
    }

    struct Weather: Codable, Equatable, Sendable {
        static let unavailableCondition = "天气状况无数据"

        struct Conditions: Codable, Equatable, Sendable {
            let title: String
            let symbol: String
            let temperature: Double?
        }

        struct Forecast: Codable, Equatable, Sendable, Identifiable {
            let time: String
            let title: String
            let symbol: String
            let low: Double?
            let high: Double?
            let rain: Double?
            var id: String { time }
            var isHourly: Bool { time.contains("T") }
        }

        let place: String
        let current: Conditions?
        let forecast: [Forecast]
        var locationKey: String? = nil

        var dailyForecasts: [Forecast] { forecast.filter { !$0.isHourly } }
        var hourlyForecasts: [Forecast] { forecast.filter(\.isHourly) }
        var summaryForecast: Forecast? { forecast.first { !$0.isHourly } ?? forecast.first }

        fileprivate func matchesLocation(_ other: Weather) -> Bool {
            if let locationKey, let otherKey = other.locationKey { return locationKey == otherKey }
            // Older histories store only the display name.
            return place.compare(other.place, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }

        fileprivate func merging(after previous: Weather?) -> Weather {
            var periods: [String: Forecast] = [:]
            for next in (previous?.forecast ?? []) + forecast {
                let earlier = periods[next.time]
                let missingCondition = next.title == Self.unavailableCondition
                periods[next.time] = Forecast(time: next.time,
                                              title: missingCondition ? earlier?.title ?? next.title : next.title,
                                              symbol: missingCondition ? earlier?.symbol ?? next.symbol : next.symbol,
                                              low: next.low ?? earlier?.low, high: next.high ?? earlier?.high,
                                              rain: next.rain ?? earlier?.rain)
            }
            let earlier = previous?.current
            let conditions = current.map { latest in
                let missingCondition = latest.title == Self.unavailableCondition
                return Conditions(title: missingCondition ? earlier?.title ?? latest.title : latest.title,
                                  symbol: missingCondition ? earlier?.symbol ?? latest.symbol : latest.symbol,
                                  temperature: latest.temperature ?? earlier?.temperature)
            }
            return Weather(place: previous?.place ?? place, current: conditions ?? earlier,
                           forecast: periods.values.sorted { $0.time < $1.time },
                           locationKey: locationKey ?? previous?.locationKey)
        }
    }

    struct Schedule: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Equatable, Sendable {
            case calendar, reminders, timer, alarm, notes, memory

            var title: String {
                switch self {
                case .calendar: "日历"
                case .reminders: "提醒事项"
                case .timer: "计时器"
                case .alarm: "闹钟"
                case .memory: "助手记忆"
                case .notes: "备忘录"
                }
            }

            var symbol: String {
                switch self {
                case .calendar: "calendar"
                case .reminders: "checklist"
                case .timer: "timer"
                case .alarm: "alarm"
                case .memory: "bookmark"
                case .notes: "note.text"
                }
            }

            var app: String? {
                switch self {
                case .calendar: "com.apple.iCal"
                case .reminders: "com.apple.reminders"
                case .memory: nil
                case .notes: "com.apple.Notes"
                case .timer, .alarm: "com.apple.clock"
                }
            }
        }

        struct Item: Codable, Equatable, Sendable {
            enum CompletionTarget: Codable, Hashable, Sendable {
                case calendar(CalendarOccurrence)
                case reminder(ReminderOccurrence)
            }

            struct CalendarOccurrence: Codable, Hashable, Sendable {
                let id: String
                let occurrence: Date?
                var calendarID: String? = nil
            }

            struct ReminderOccurrence: Codable, Hashable, Sendable {
                let id: String
                let occurrence: Date?
                let recurring: Bool
            }

            let title: String
            let subtitle: String
            var completed = false
            var completionTarget: CompletionTarget? = nil
        }

        let kind: Kind
        let status: String?
        let items: [Item]
        var hasMore = false
        var remainingCount: Int? = nil
    }

    struct Action: Codable, Equatable, Sendable {
        let title: String
        let detail: String
        let symbol: String
        var destination: URL? = nil
    }

    struct Handoff: Codable, Equatable, Sendable {
        let id: String
        let kind: CuetHandoffRecord.Kind
        let title: String
        let detail: String
        let channelID: String
        var taskID: String? = nil
        var status: CuetHandoffRecord.Status = .handedOff
        var resultSummary: String? = nil

        init(record: CuetHandoffRecord) {
            self.id = record.id
            self.kind = record.kind
            self.title = record.title
            self.detail = record.detail
            self.channelID = record.channelID
            self.taskID = record.taskID
            self.status = record.status
            self.resultSummary = record.resultSummary
        }

        init(id: String, kind: CuetHandoffRecord.Kind, title: String, detail: String,
             channelID: String, taskID: String? = nil, status: CuetHandoffRecord.Status = .handedOff,
             resultSummary: String? = nil) {
            self.id = id
            self.kind = kind
            self.title = title
            self.detail = detail
            self.channelID = channelID
            self.taskID = taskID
            self.status = status
            self.resultSummary = resultSummary
        }

    }
}

extension Array where Element == PiriReplyCard {
    /// All call surfaces use the same per-reply accumulation rules. A nil
    /// result avoids publishing another update for an unchanged receipt.
    func addingReplyCard(_ card: PiriReplyCard) -> Self? {
        let resolved = card.normalized
        var updated = self
        if case .weather(let weather) = resolved {
            if let index = firstIndex(where: {
                guard case .weather(let existing) = $0 else { return false }
                return weather.matchesLocation(existing)
            }), case .weather(let existing) = self[index] {
                updated[index] = .weather(weather.merging(after: existing))
            } else {
                updated.append(.weather(weather.merging(after: nil)))
            }
        } else if case .worldTime(let time) = resolved, !time.isConversion,
                  let index = firstIndex(where: {
                      guard case .worldTime(let existing) = $0 else { return false }
                      return !existing.isConversion && existing.zone == time.zone
                  }) {
            updated[index] = resolved
        } else if case .handoff(let handoff) = resolved,
                  let index = firstIndex(where: {
                      guard case .handoff(let existing) = $0 else { return false }
                      return existing.id == handoff.id || (handoff.taskID != nil && existing.taskID == handoff.taskID)
                  }) {
            updated[index] = resolved
        } else if case .link(let url) = resolved {
            let key = PiriReplyLinks.Entry(url: url, label: nil).id
            guard !contains(where: {
                guard case .link(let existing) = $0 else { return false }
                return PiriReplyLinks.Entry(url: existing, label: nil).id == key
            }) else { return nil }
            updated.append(resolved)
        } else {
            guard !contains(resolved) else { return nil }
            updated.append(resolved)
        }
        return updated == self ? nil : updated
    }

    func coalescingReplyCards() -> Self {
        reduce(into: []) { cards, receipt in
            if let updated = cards.addingReplyCard(receipt) { cards = updated }
        }
    }
}

private extension PiriReplyCard {
    var normalized: PiriReplyCard {
        switch self {
        case .files(let card):
            var seen = Set<URL>()
            let items = card.items.filter { seen.insert($0.url.isFileURL ? $0.url.standardizedFileURL : $0.url).inserted }
            return .files(.init(title: card.title, detail: card.detail, items: items, hasMore: card.hasMore))
        case .schedule(let card):
            var indices: [Schedule.Item.CompletionTarget: Int] = [:]
            var items: [Schedule.Item] = []
            for item in card.items {
                if let target = item.completionTarget {
                    if let index = indices[target] {
                        items[index] = item
                        continue
                    }
                    indices[target] = items.count
                }
                items.append(item)
            }
            return .schedule(.init(kind: card.kind, status: card.status, items: items,
                                   hasMore: card.hasMore, remainingCount: card.remainingCount))
        default:
            return self
        }
    }
}

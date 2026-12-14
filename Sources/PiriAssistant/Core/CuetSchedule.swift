import Foundation

package struct CuetSchedule {
    package let at: Date
    package let request: String
    package let weekdays: Bool

    init?(_ args: [String: Any], user: String, now: Date = .now) {
        guard let hour = args["hour"] as? Int, (0..<24).contains(hour),
              let minute = args["minute"] as? Int, (0..<60).contains(minute),
              let frequency = args["frequency"] as? String, ["daily", "weekdays"].contains(frequency),
              let request = args["request"] as? String, !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              user.localizedCaseInsensitiveContains(request),
              let next = Calendar.current.nextDate(after: now, matching: .init(hour: hour, minute: minute),
                                                  matchingPolicy: .nextTime) else { return nil }
        self.request = request
        weekdays = frequency == "weekdays"
        at = Self.first(next, weekdays: weekdays)
    }

    package static func first(_ date: Date, weekdays: Bool) -> Date {
        guard weekdays else { return date }
        let calendar = Calendar.current
        let day = calendar.component(.weekday, from: date)
        return calendar.date(byAdding: .day, value: day == 1 ? 1 : day == 7 ? 2 : 0, to: date) ?? date
    }
}

enum CuetModelRoute {
    static func needsReasoning(_ text: String, attached: Bool) -> Bool {
        attached || text.count > 120 || PiriDesktopRoute.isSequence(text) ||
            text.range(of: #"(?i)分析|比较|对比|先.+再|然后|调研|规划|最便宜|航班|总结|排查|diagnose|compare|research|plan |analyze|比較|調査"#,
                       options: .regularExpression) != nil
    }

    static func choose(pinned: String? = nil, primary: String?, advanced: String, complex: Bool, image: Bool,
                       models: [PiModelOption]) -> String? {
        // A missing catalog entry (e.g. during startup) must not silently
        // turn an explicit choice into Auto or the advanced model.
        if let pinned, !pinned.isEmpty { return pinned }
        guard complex, !advanced.isEmpty else { return primary }
        if image, let option = models.first(where: {
            $0.id == advanced || "\($0.provider):\($0.id)" == advanced || "\($0.provider)/\($0.id)" == advanced
        }), !option.supportsImages { return primary }
        return advanced
    }
}

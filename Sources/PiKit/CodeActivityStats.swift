import Foundation

public struct CodeActivityRecord {
    public var messageCount: Int, totalTokens: Int, inputTokens: Int, outputTokens: Int
    public var model: String?, updatedAt: String?
    public var messageTimes: [Double], activity: [String: Int], usageSamples: [CodeUsageSample]
    public init(messageCount: Int, totalTokens: Int, inputTokens: Int = 0, outputTokens: Int = 0, model: String? = nil, updatedAt: String? = nil, messageTimes: [Double] = [], activity: [String: Int] = [:], usageSamples: [CodeUsageSample] = []) {
        self.messageCount = messageCount; self.totalTokens = totalTokens; self.inputTokens = inputTokens; self.outputTokens = outputTokens
        self.model = model; self.updatedAt = updatedAt; self.messageTimes = messageTimes; self.activity = activity; self.usageSamples = usageSamples
    }
}

public struct CodeStats {
    public struct Model { public var name: String; public var input = 0; public var output = 0; public var total = 0 }
    public var sessions = 0, messages = 0, total = 0, activeDays = 0
    public var peakHour = "—", partialTokens = false
    public var daily: [String: Int] = [:], modelDaily: [String: [String: Int]] = [:]
    public var models: [Model] = [], chartDays: [String] = [], chartMax = 0
    public static func day(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
    public init(records: [CodeActivityRecord], days: Int, now: Date = .now) {
        let calendar = Calendar.current, today = calendar.startOfDay(for: now)
        let cutoff = days == 0 ? -Double.infinity : (calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today).timeIntervalSince1970
        var hours: [Int: Int] = [:], rangedDays = Set<String>(), byModel: [String: Model] = [:]
        for record in records where record.messageCount > 0 {
            let times = record.messageTimes
            let ranged = times.filter { $0 >= cutoff && $0 <= now.timeIntervalSince1970 }
            let updated = ISO8601DateFormatter().date(from: record.updatedAt ?? "")?.timeIntervalSince1970 ?? 0
            if days == 0 || !ranged.isEmpty || times.isEmpty && updated >= cutoff { sessions += 1 }
            messages += days == 0 ? record.messageCount : ranged.count
            for timestamp in times {
                let date = Date(timeIntervalSince1970: timestamp), key = Self.day(date)
                daily[key, default: 0] += 1
                if timestamp >= cutoff { rangedDays.insert(key); hours[calendar.component(.hour, from: date), default: 0] += 1 }
            }
            if times.isEmpty {
                for (day, count) in record.activity { daily[day, default: 0] += count; if days == 0 || day >= Self.day(Date(timeIntervalSince1970: cutoff)) { rangedDays.insert(day) } }
            }
            let samples = record.usageSamples
            for sample in samples where sample.timestamp >= cutoff && sample.timestamp <= now.timeIntervalSince1970 {
                var model = byModel[sample.model] ?? Model(name: sample.model)
                model.input += sample.usage.input; model.output += sample.usage.output; model.total += sample.usage.total; byModel[sample.model] = model
                modelDaily[Self.day(Date(timeIntervalSince1970: sample.timestamp)), default: [:]][sample.model, default: 0] += sample.usage.total
                total += sample.usage.total
            }
            let remainder = max(0, record.totalTokens - samples.reduce(0) { $0 + $1.usage.total })
            if remainder > 0 {
                if days == 0 || !times.isEmpty && (times.min() ?? 0) >= cutoff {
                    let name = record.model ?? "—"
                    var model = byModel[name] ?? Model(name: name)
                    model.total += remainder
                    model.input += max(0, record.inputTokens - samples.reduce(0) { $0 + $1.usage.input })
                    model.output += max(0, record.outputTokens - samples.reduce(0) { $0 + $1.usage.output })
                    byModel[name] = model; total += remainder
                } else if updated >= cutoff { partialTokens = true }
            }
        }
        activeDays = rangedDays.count
        if let hour = hours.sorted(by: { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }).first?.key { peakHour = "\(hour == 0 ? 12 : hour > 12 ? hour - 12 : hour) \(hour < 12 ? "AM" : "PM")" }
        models = byModel.values.sorted { $0.total == $1.total ? $0.name < $1.name : $0.total > $1.total }
        chartDays = (0..<(days == 0 ? 30 : days)).reversed().map { Self.day(calendar.date(byAdding: .day, value: -$0, to: today) ?? today) }
        chartMax = modelDaily.values.map { $0.values.reduce(0, +) }.max() ?? 0
    }
}

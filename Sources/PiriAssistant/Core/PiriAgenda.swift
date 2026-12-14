import CoreFoundation
import EventKit
import Foundation
import MapKit

/// For one user-requested operation at a time. EventKit access is requested only when a valid operation needs it.
@MainActor
final class PiriAgenda {
    private typealias ScheduleItem = PiriReplyCard.Schedule.Item
    private lazy var store = EKEventStore()

    func calendar(_ args: [String: Any], valid: () -> Bool) async -> PiToolResult {
        do {
            try Self.checkpoint(valid)
            let arguments = Arguments(values: args)
            let zone = try arguments.timeZone()
            let action = try arguments.requiredString("action")
            switch action {
            case "list":
                let request = try CalendarList(arguments, zone: zone)
                try await authorize(.event, valid: valid)
                return try listEvents(request, zone: zone, valid: valid)
            case "create", "update":
                let request = try EventChange(arguments, creating: action == "create", zone: zone)
                try await authorize(.event, valid: valid)
                return try saveEvent(request, zone: zone, valid: valid)
            default:
                throw Failure("日历操作应为 list、create 或 update。")
            }
        } catch {
            return PiToolResult(text: error.localizedDescription, ok: false)
        }
    }

    /// Turns verified Mail evidence into an immutable proposal. Only the review card can commit it.
    func previewMailChange(_ args: [String: Any], evidence: PiriMailEvidence?,
                           valid: () -> Bool) async -> PiToolResult {
        do {
            guard let evidence, let quote = evidence.verifiedQuote(args["source_quote"]) else {
                throw Failure("先读取匹配的原邮件，并提供包含改期信息的原文。当前没有足够依据修改日历。")
            }
            let allowed: Set<String> = ["action", "id", "occurrence", "title", "calendar", "start", "end",
                                        "timezone", "source_quote", "include_images"]
            guard Set(args.keys).isSubset(of: allowed) else {
                throw Failure("请只提交邮件中有依据的日期和时间变更。")
            }
            let arguments = Arguments(values: args)
            let action = try arguments.requiredString("action")
            let creating = action == "create"
            guard creating || action == "update",
                  let rawStart = try arguments.string("start"), Self.hasExplicitOffset(rawStart) else {
                throw Failure("请提供邮件中有依据的新日期、时间和时区。")
            }
            if let end = try arguments.string("end"), !Self.hasExplicitOffset(end) {
                throw Failure("结束时间也需要明确时区。")
            }
            let zone = try arguments.timeZone()
            let request = try EventChange(arguments, creating: creating, zone: zone)
            guard let parsed = request.start, !parsed.dateOnly else { throw Failure("请提供精确日期和时间。") }
            try await authorize(.event, valid: valid)
            let event = try request.id.map { try eventForChange(id: $0, occurrenceStart: request.occurrence) }
            if let event, event.isAllDay { throw Failure("全天日程的改期请在日历中确认。") }
            if let event, event.attendees?.contains(where: { !$0.isCurrentUser }) == true {
                throw Failure("这条日程有其他受邀人。请在日历中确认改期与通知方式。")
            }
            let duration = event.map { $0.endDate.timeIntervalSince($0.startDate) } ?? 3600
            let newEnd = request.end?.date ?? parsed.date.addingTimeInterval(duration)
            guard newEnd > parsed.date else { throw Failure("结束时间必须晚于开始时间。") }
            let requestedCalendar = try namedCalendar(request.calendar, entity: .event)
            if let event, let requestedCalendar, requestedCalendar.calendarIdentifier != event.calendar.calendarIdentifier {
                throw Failure("此处只更新原日程的时间。请使用原日程的日历。")
            }
            guard let calendar = event?.calendar ?? requestedCalendar ?? store.defaultCalendarForNewEvents,
                  calendar.allowsContentModifications else { throw Failure("未找到可编辑的日历。") }
            if let event, let requestedTitle = request.title, requestedTitle != event.title {
                throw Failure("此处只更新原日程的时间。请保留原日程标题。")
            }
            let original: PiriMailCalendarChange.Original? = event.flatMap { existing in
                request.id.map { .init(id: $0, occurrence: request.occurrence, start: existing.startDate,
                                       end: existing.endDate, timeZone: existing.timeZone ?? .current) }
            }
            let change = PiriMailCalendarChange(
                source: evidence.source, subject: evidence.subject, quote: quote,
                title: event?.title ?? request.title ?? "", calendarID: calendar.calendarIdentifier,
                calendarName: calendar.title, original: original, start: parsed.date, end: newEnd,
                timeZone: request.eventZone ?? parsed.zone
            )
            try Self.checkpoint(valid)
            return .init(text: "已准备「\(change.title)」的日历变更，并展示原邮件、时间和确认按钮。正在等待用户确认，尚未保存。",
                         replyCard: .mailCalendarChange(change))
        } catch {
            return .init(text: error.localizedDescription, ok: false)
        }
    }

    func commitMailChange(_ change: PiriMailCalendarChange) async throws {
        let valid = { !Task.isCancelled }
        try await authorize(.event, valid: valid)
        guard let calendar = store.calendar(withIdentifier: change.calendarID), calendar.allowsContentModifications else {
            throw Failure("原日历已不可编辑。请重新查询。")
        }
        var fields: [String: Any] = [
            "title": change.title, "calendar": change.calendarID,
            "start": timestamp(change.start, zone: change.timeZone),
            "end": timestamp(change.end, zone: change.timeZone),
            "timezone": change.timeZone.identifier
        ]
        if let original = change.original {
            let event = try eventForChange(id: original.id, occurrenceStart: original.occurrence)
            guard event.title == change.title, event.calendar.calendarIdentifier == change.calendarID,
                  !event.isAllDay else { throw Failure("原日程已变更。请从邮件重新核对。") }
            if event.attendees?.contains(where: { !$0.isCurrentUser }) == true {
                throw Failure("这条日程有其他受邀人。请在日历中确认改期与通知方式。")
            }
            if event.startDate == change.start, event.endDate == change.end { return }
            guard event.startDate == original.start, event.endDate == original.end,
                  (event.timeZone ?? .current) == original.timeZone else {
                throw Failure("日程时间已变更。请从邮件重新核对。")
            }
            fields["id"] = original.id
            if let occurrence = original.occurrence {
                fields["occurrence"] = timestamp(occurrence, zone: original.timeZone)
            }
        } else {
            let candidates = store.events(matching: store.predicateForEvents(
                withStart: change.start, end: change.end, calendars: [calendar]
            ))
            if candidates.contains(where: {
                $0.title == change.title && $0.startDate == change.start && $0.endDate == change.end && !$0.isAllDay
            }) { return }
        }
        let request = try EventChange(Arguments(values: fields), creating: change.original == nil, zone: change.timeZone)
        _ = try saveEvent(request, zone: change.timeZone, valid: valid)
    }

    private static func hasExplicitOffset(_ value: String) -> Bool {
        value.range(of: #"(?:Z|[+-]\d{2}:\d{2})$"#, options: .regularExpression) != nil
    }

    func reminders(_ args: [String: Any], valid: () -> Bool) async -> PiToolResult {
        do {
            try Self.checkpoint(valid)
            let arguments = Arguments(values: args)
            let zone = try arguments.timeZone()
            let action = try arguments.requiredString("action")
            switch action {
            case "list":
                let request = try ReminderList(arguments)
                try await authorize(.reminder, valid: valid)
                return try await listReminders(request, zone: zone, valid: valid)
            case "create":
                let request = try ReminderDraft(arguments, zone: zone)
                try await authorize(.reminder, valid: valid)
                let geofence: EKAlarm?
                if let location = request.location {
                    geofence = try await location.alarm(valid: valid)
                } else {
                    geofence = nil
                }
                return try createReminder(request, geofence: geofence, zone: zone, valid: valid)
            case "complete":
                let id = try arguments.requiredString("id")
                try await authorize(.reminder, valid: valid)
                return try completeReminder(id: id, zone: zone, valid: valid)
            default:
                throw Failure("提醒事项操作应为 list、create 或 complete。")
            }
        } catch {
            return PiToolResult(text: error.localizedDescription, ok: false)
        }
    }

    /// Applies a click made on a previously displayed native reminder occurrence.
    func setReminderCompletion(_ target: PiriReplyCard.Schedule.Item.ReminderOccurrence, completed: Bool) async throws -> Bool {
        let valid = { !Task.isCancelled }
        try await authorize(.reminder, valid: valid)
        let reminder = try reminder(withID: target.id)
        guard reminder.hasRecurrenceRules == target.recurring,
              !target.recurring || (target.occurrence != nil && reminderOccurrence(reminder) == target.occurrence) else {
            throw Failure("这条重复提醒已更新。请重新查询后勾选对应的一次提醒。")
        }
        return try saveCompletion(reminder, completed: completed, valid: valid)?.isCompleted ?? true
    }

    private func authorize(_ entity: EKEntityType, valid: () -> Bool) async throws {
        try Self.checkpoint(valid)
        let name = entity == .event ? "日历" : "提醒事项"
        let status = EKEventStore.authorizationStatus(for: entity)
        if status == .fullAccess { return }
        let denied = Failure("请在“系统设置 → 隐私与安全性 → \(name)”中允许 Plaude 完全访问。")
        guard status == .notDetermined || status == .writeOnly else { throw denied }

        let key = entity == .event ? "NSCalendarsFullAccessUsageDescription" : "NSRemindersFullAccessUsageDescription"
        guard Bundle.main.object(forInfoDictionaryKey: key) is String else {
            throw Failure("请从 Plaude.app 打开 Plaude，再授权访问\(name)。")
        }
        let granted: Bool
        if entity == .event {
            granted = try await store.requestFullAccessToEvents()
        } else {
            granted = try await store.requestFullAccessToReminders()
        }
        try Self.checkpoint(valid)
        guard granted, EKEventStore.authorizationStatus(for: entity) == .fullAccess else { throw denied }
    }

    private static func checkpoint(_ valid: () -> Bool) throws {
        guard !Task.isCancelled, valid() else { throw Failure("本次请求已结束。") }
    }

    private func listEvents(_ request: CalendarList, zone: TimeZone, valid: () -> Bool) throws -> PiToolResult {
        let calendars = try namedCalendar(request.calendar, entity: .event).map { [$0] }
        let predicate = store.predicateForEvents(withStart: request.start, end: request.end, calendars: calendars)
        let events = store.events(matching: predicate).sorted {
            if $0.startDate != $1.startDate { return $0.startDate < $1.startDate }
            return ($0.eventIdentifier ?? "") < ($1.eventIdentifier ?? "")
        }
        try Self.checkpoint(valid)
        let visible = events.prefix(request.limit)
        let records = visible.map { eventRecord($0, zone: zone) }
        return try result([
            "events": records,
            "start": timestamp(request.start, zone: zone),
            "end": timestamp(request.end, zone: zone),
            "truncated": events.count > request.limit,
            "timezone": zone.identifier
        ], kind: .calendar, records: records, total: events.count,
           completionTargets: visible.map(calendarTarget))
    }

    private func saveEvent(_ request: EventChange, zone: TimeZone, valid: () -> Bool) throws -> PiToolResult {
        let event: EKEvent
        if let id = request.id {
            event = try eventForChange(id: id, occurrenceStart: request.occurrence)
            guard event.calendar.allowsContentModifications else { throw Failure("此日程所在的日历为只读。") }
        } else {
            event = EKEvent(eventStore: store)
        }

        let calendar = try namedCalendar(request.calendar, entity: .event)
            ?? (request.id == nil ? store.defaultCalendarForNewEvents : event.calendar)
        guard let calendar, calendar.allowsContentModifications else {
            throw Failure("未找到可写的日历。请指定一个可编辑的日历。")
        }

        let priorStart = event.startDate
        let priorEnd = event.endDate
        let allDay = request.allDay ?? (request.id == nil ? request.start?.dateOnly == true : event.isAllDay)
        if request.id != nil, allDay != event.isAllDay, request.start == nil {
            throw Failure("切换全天状态时请提供新的 start。")
        }
        let eventZone = allDay ? TimeZone.current : request.eventZone ?? request.start?.zone ?? event.timeZone ?? zone
        let nativeClock = Self.gregorian(eventZone)
        if [request.start, request.end].compactMap({ $0 }).contains(where: { $0.dateOnly != allDay }) {
            throw Failure("全天日程请使用 YYYY-MM-DD，定时日程请提供日期和时间。")
        }
        guard let start = request.start?.forStorage(allDay: allDay) ?? priorStart else {
            throw Failure("新建日程需要 start。")
        }
        let end: Date
        if let provided = request.end {
            end = provided.forStorage(allDay: allDay)
        } else if request.start == nil, let priorEnd {
            end = priorEnd
        } else if let priorStart, let priorEnd, allDay == event.isAllDay {
            if allDay {
                let days = max(1, nativeClock.dateComponents([.day], from: priorStart, to: priorEnd).day ?? 1)
                end = nativeClock.date(byAdding: .day, value: days, to: start) ?? start
            } else {
                end = start.addingTimeInterval(priorEnd.timeIntervalSince(priorStart))
            }
        } else {
            end = allDay ? nativeClock.date(byAdding: .day, value: 1, to: start) ?? start : start.addingTimeInterval(3600)
        }
        guard end > start else { throw Failure("结束时间必须晚于开始时间。全天日程的 end 为不包含的结束日期。") }

        try Self.checkpoint(valid)
        if let title = request.title { event.title = title }
        if let notes = request.notes { event.notes = notes }
        event.calendar = calendar
        event.isAllDay = allDay
        if request.id == nil || request.start != nil || request.allDay != nil || request.eventZone != nil {
            event.timeZone = allDay ? nil : eventZone
        }
        event.startDate = start
        event.endDate = end
        if let minutes = request.alert {
            let offset = -Double(minutes) * 60
            if event.alarms?.contains(where: { $0.absoluteDate == nil && $0.relativeOffset == offset }) != true {
                event.addAlarm(EKAlarm(relativeOffset: offset))
            }
        }
        do {
            try Self.checkpoint(valid)
            try store.save(event, span: .thisEvent, commit: true)
        } catch {
            if request.id != nil { _ = event.refresh() }
            throw error
        }
        let record = eventRecord(event, zone: zone)
        return try result([
            "action": request.id == nil ? "created" : "updated",
            "event": record,
            "timezone": zone.identifier
        ], kind: .calendar, records: [record], status: request.id == nil ? "已创建" : "已更新",
           completionTargets: [calendarTarget(event)])
    }

    private func eventForChange(id: String, occurrenceStart: Date?) throws -> EKEvent {
        if let occurrenceStart {
            let search = store.predicateForEvents(withStart: occurrenceStart.addingTimeInterval(-1),
                                                  end: occurrenceStart.addingTimeInterval(1), calendars: nil)
            let matches = store.events(matching: search).filter {
                ($0.eventIdentifier ?? $0.calendarItemIdentifier) == id
                    && abs($0.startDate.timeIntervalSince(occurrenceStart)) < 0.001
            }
            guard matches.count == 1, let event = matches.first else {
                throw Failure("找不到与 ID 和 occurrence 同时匹配的唯一日程。请重新查询该日程。")
            }
            return event
        }
        guard let event = store.event(withIdentifier: id) ?? (store.calendarItem(withIdentifier: id) as? EKEvent) else {
            throw Failure("找不到该日程。请重新查询后使用返回的 ID。")
        }
        guard !event.hasRecurrenceRules, !event.isDetached else {
            throw Failure("修改重复日程需要同时提供列表中返回的 occurrence。")
        }
        return event
    }

    private func listReminders(_ request: ReminderList, zone: TimeZone, valid: () -> Bool) async throws -> PiToolResult {
        let calendars = try namedCalendar(request.list, entity: .reminder).map { [$0] }
        let predicate = store.predicateForReminders(in: calendars)
        try Self.checkpoint(valid)
        let reminders: [EKReminder]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0) }
        }
        try Self.checkpoint(valid)
        guard let reminders else { throw Failure("读取提醒事项失败。") }
        let clock = Self.gregorian(zone)
        let filtered = reminders.filter {
            request.status == "all" || $0.isCompleted == (request.status == "completed")
        }
        let sorted = filtered.sorted {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            if $0.isCompleted, $0.completionDate != $1.completionDate {
                return ($0.completionDate ?? .distantPast) > ($1.completionDate ?? .distantPast)
            }
            let lhs = $0.dueDateComponents.flatMap { clock.date(from: $0) } ?? .distantFuture
            let rhs = $1.dueDateComponents.flatMap { clock.date(from: $0) } ?? .distantFuture
            if lhs != rhs { return lhs < rhs }
            return $0.calendarItemIdentifier < $1.calendarItemIdentifier
        }
        let visible = sorted.prefix(request.limit)
        let records = visible.map { reminderRecord($0, zone: zone) }
        return try result([
            "reminders": records,
            "status": request.status,
            "truncated": sorted.count > request.limit,
            "timezone": zone.identifier
        ], kind: .reminders, records: records, total: sorted.count,
           completionTargets: visible.map(reminderTarget))
    }

    private func createReminder(_ request: ReminderDraft, geofence: EKAlarm?, zone: TimeZone,
                                valid: () -> Bool) throws -> PiToolResult {
        let calendar = try namedCalendar(request.list, entity: .reminder) ?? store.defaultCalendarForNewReminders()
        guard let calendar, calendar.allowsContentModifications else {
            throw Failure("未找到可写的提醒事项列表。请指定一个可编辑的列表。")
        }
        try Self.checkpoint(valid)
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = request.title
        reminder.notes = request.notes
        if let geofence { reminder.addAlarm(geofence) }

        if let due = request.due {
            let dueZone = request.explicitZone ?? (request.frequency == nil ? due.zone : zone)
            let gregorian = Self.gregorian(dueZone)
            let fields: Set<Calendar.Component> = due.dateOnly ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute, .second]
            var components = gregorian.dateComponents(fields, from: due.forStorage(allDay: due.dateOnly, zone: dueZone))
            components.calendar = gregorian
            components.timeZone = due.dateOnly ? nil : dueZone
            reminder.dueDateComponents = components
            if let frequency = request.frequency {
                reminder.startDateComponents = components
                reminder.addRecurrenceRule(EKRecurrenceRule(recurrenceWith: frequency, interval: 1, end: nil))
            }
            if !due.dateOnly {
                let offset = -Double(request.alert ?? 0) * 60
                let alarm = request.frequency == nil
                    ? EKAlarm(absoluteDate: due.date.addingTimeInterval(offset))
                    : EKAlarm(relativeOffset: offset)
                reminder.addAlarm(alarm)
            }
        }

        try Self.checkpoint(valid)
        try store.save(reminder, commit: true)
        let saved: EKReminder
        if let geofence {
            guard let stored = store.calendarItem(withIdentifier: reminder.calendarItemIdentifier) as? EKReminder,
                  let location = geofence.structuredLocation?.geoLocation,
                  stored.alarms?.contains(where: { alarm in
                      alarm.proximity == geofence.proximity
                          && alarm.structuredLocation?.geoLocation.map { $0.distance(from: location) < 10 } == true
                  }) == true else {
                do {
                    try store.remove(reminder, commit: true)
                } catch {
                    throw Failure("提醒事项列表无法确认地点触发。请在系统提醒事项中检查刚创建的项目。")
                }
                throw Failure("这个列表没有保存地点触发条件。请选择支持地点提醒的列表。")
            }
            saved = stored
        } else {
            saved = reminder
        }
        return try reminderResult(reminderRecord(saved, zone: zone), target: reminderTarget(saved),
                                  action: "created", zone: zone)
    }

    private func completeReminder(id: String, zone: TimeZone, valid: () -> Bool) throws -> PiToolResult {
        let reminder = try reminder(withID: id)
        var record = reminderRecord(reminder, zone: zone)
        let target = reminderTarget(reminder)
        if let stored = try saveCompletion(reminder, completed: true, valid: valid) {
            record = reminderRecord(stored, zone: zone)
        } else {
            record["completed"] = true
        }
        return try reminderResult(record, target: target, action: "completed", zone: zone)
    }

    private func reminder(withID id: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw Failure("找不到该提醒事项。请重新查询后使用返回的 ID。")
        }
        guard reminder.calendar.allowsContentModifications else { throw Failure("此提醒事项所在的列表为只读。") }
        return reminder
    }

    /// Confirms the persisted state. A completed repeat can advance, leaving no item at its old date.
    private func saveCompletion(_ reminder: EKReminder, completed: Bool, valid: () -> Bool) throws -> EKReminder? {
        try Self.checkpoint(valid)
        guard reminder.isCompleted != completed else { return reminder }
        let id = reminder.calendarItemIdentifier
        let occurrence = reminderOccurrence(reminder)
        reminder.isCompleted = completed
        do {
            try store.save(reminder, commit: true)
        } catch {
            _ = reminder.refresh()
            throw error
        }
        let stored = store.calendarItem(withIdentifier: id) as? EKReminder
        if let occurrence, completed, stored.flatMap(reminderOccurrence) != occurrence { return nil }
        guard let stored, stored.isCompleted == completed else {
            throw Failure("无法确认提醒事项的最新状态。请重新查询后再试。")
        }
        return stored
    }

    private func calendarTarget(_ event: EKEvent) -> ScheduleItem.CompletionTarget? {
        let id = event.calendarItemExternalIdentifier ?? event.calendarItemIdentifier
        guard !id.isEmpty else { return nil }
        var occurrence: Date?
        if event.hasRecurrenceRules || event.isDetached {
            let original: Date? = event.occurrenceDate ?? event.startDate
            guard let original else { return nil }
            if event.isAllDay {
                let day = Self.gregorian(.current).dateComponents([.year, .month, .day], from: original)
                occurrence = Self.gregorian(.gmt).date(from: day) ?? original
            } else {
                occurrence = original
            }
        }
        return .calendar(.init(id: id, occurrence: occurrence, calendarID: event.calendar.calendarIdentifier))
    }

    private func reminderTarget(_ reminder: EKReminder) -> ScheduleItem.CompletionTarget? {
        guard reminder.calendar.allowsContentModifications, !reminder.calendarItemIdentifier.isEmpty else { return nil }
        let occurrence = reminderOccurrence(reminder)
        guard !reminder.hasRecurrenceRules || occurrence != nil else { return nil }
        return .reminder(.init(id: reminder.calendarItemIdentifier, occurrence: occurrence, recurring: reminder.hasRecurrenceRules))
    }

    private func reminderOccurrence(_ reminder: EKReminder) -> Date? {
        guard reminder.hasRecurrenceRules,
              var components = reminder.dueDateComponents ?? reminder.startDateComponents else { return nil }
        // Floating occurrences use a fixed zone as their card identity.
        let calendar = Self.gregorian(components.timeZone ?? .gmt)
        components.calendar = calendar
        components.timeZone = calendar.timeZone
        return calendar.date(from: components)
    }

    private func namedCalendar(_ name: String?, entity: EKEntityType) throws -> EKCalendar? {
        guard let name else { return nil }
        let calendars = store.calendars(for: entity)
        if let idMatch = calendars.first(where: { $0.calendarIdentifier == name }) { return idMatch }
        let titleMatches = calendars.filter { $0.title == name }
        if titleMatches.count == 1 { return titleMatches[0] }
        let description = entity == .event ? "日历" : "提醒事项列表"
        if titleMatches.count > 1 {
            let candidates = titleMatches.sorted(by: { $0.calendarIdentifier < $1.calendarIdentifier })
                .map { "\($0.source.title): \($0.calendarIdentifier)" }.joined(separator: "、")
            throw Failure("有多个同名\(description)。请使用对应 ID：\(candidates)")
        }
        throw Failure("找不到名为“\(name)”的\(description)。")
    }

    private func eventRecord(_ event: EKEvent, zone: TimeZone) -> [String: Any] {
        let dateZone = event.isAllDay ? TimeZone.current : zone
        var record: [String: Any] = [
            "id": event.eventIdentifier ?? event.calendarItemIdentifier,
            "title": event.title ?? "",
            "calendar": event.calendar.title,
            "calendar_id": event.calendar.calendarIdentifier,
            "all_day": event.isAllDay,
            "start": event.isAllDay ? day(event.startDate, zone: dateZone) : timestamp(event.startDate, zone: dateZone),
            "end": event.isAllDay ? day(event.endDate, zone: dateZone) : timestamp(event.endDate, zone: dateZone),
            "recurring": event.hasRecurrenceRules || event.isDetached
        ]
        if event.hasRecurrenceRules || event.isDetached {
            record["occurrence"] = timestamp(event.startDate, zone: dateZone)
        }
        if let notes = event.notes, !notes.isEmpty { record["notes"] = notes }
        return record
    }

    private func reminderRecord(_ reminder: EKReminder, zone: TimeZone) -> [String: Any] {
        var record: [String: Any] = [
            "id": reminder.calendarItemIdentifier,
            "title": reminder.title ?? "",
            "list": reminder.calendar.title,
            "list_id": reminder.calendar.calendarIdentifier,
            "completed": reminder.isCompleted,
            "recurring": reminder.hasRecurrenceRules
        ]
        if let components = reminder.dueDateComponents {
            let dueZone = components.timeZone ?? zone
            if let due = Self.gregorian(dueZone).date(from: components) {
                record["due"] = components.hour == nil ? day(due, zone: dueZone) : timestamp(due, zone: zone)
            }
        }
        if let completed = reminder.completionDate { record["completed_at"] = timestamp(completed, zone: zone) }
        let locations: [[String: String]] = (reminder.alarms ?? []).compactMap { alarm in
            guard let title = alarm.structuredLocation?.title, !title.isEmpty,
                  let proximity = ReminderLocation.Direction(alarm.proximity) else { return nil }
            return ["location": title, "proximity": proximity.rawValue]
        }
        if !locations.isEmpty { record["location_alerts"] = locations }
        if let notes = reminder.notes, !notes.isEmpty { record["notes"] = notes }
        return record
    }

    private func reminderResult(_ record: [String: Any], target: ScheduleItem.CompletionTarget?,
                                action: String, zone: TimeZone) throws -> PiToolResult {
        return try result(["action": action, "reminder": record, "timezone": zone.identifier],
                          kind: .reminders, records: [record], status: action == "created" ? "已创建" : "已完成",
                          completionTargets: [target])
    }

    private func result(_ object: [String: Any], kind: PiriReplyCard.Schedule.Kind,
                        records: [[String: Any]], total: Int? = nil, status: String? = nil,
                        completionTargets: [ScheduleItem.CompletionTarget?] = []) throws -> PiToolResult {
        let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        let rows: [ScheduleItem] = records.enumerated().map { index, record in
            let title = record["title"] as? String ?? ""
            let isCalendar = kind == .calendar
            let group = record[isCalendar ? "calendar" : "list"] as? String
            let timestamp = record[isCalendar ? "start" : "due"] as? String
            let time = timestamp.map { String($0.prefix(16)).replacingOccurrences(of: "T", with: " ") }
            let day = record["all_day"] as? Bool == true ? "全天" : nil
            let location = (record["location_alerts"] as? [[String: String]])?.first.flatMap { location -> String? in
                guard let address = location["location"], let raw = location["proximity"],
                      let direction = ReminderLocation.Direction(rawValue: raw) else { return nil }
                return direction.label + address
            }
            return .init(title: title.isEmpty ? "无标题" : title,
                         subtitle: [time, day, location, group].compactMap { $0 }.joined(separator: " · "),
                         completed: record["completed"] as? Bool ?? false,
                         completionTarget: completionTargets.indices.contains(index) ? completionTargets[index] : nil)
        }
        let remainingCount = max(0, (total ?? records.count) - rows.count)
        return .init(text: String(decoding: json, as: UTF8.self),
                     replyCard: .schedule(.init(kind: kind, status: status, items: rows,
                                                hasMore: remainingCount > 0, remainingCount: remainingCount)))
    }

    private func day(_ date: Date, zone: TimeZone) -> String {
        let parts = Self.gregorian(zone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 1, parts.month ?? 1, parts.day ?? 1)
    }

    private func timestamp(_ date: Date, zone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = zone
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }

    struct ParsedDate {
        let date: Date
        let dateOnly: Bool
        fileprivate let zone: TimeZone
        fileprivate let components: DateComponents

        fileprivate func forStorage(allDay: Bool, zone: TimeZone = .current) -> Date {
            guard allDay else { return date }
            return PiriAgenda.gregorian(zone).date(from: components) ?? date
        }
    }

    nonisolated private static let datePattern = try! NSRegularExpression(pattern:
        #"^(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.(\d{1,9}))?)?(Z|[+-]\d{2}:\d{2})?)?$"#)

    nonisolated private static func gregorian(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    nonisolated static func parseDate(_ raw: String, timeZone: TimeZone) -> ParsedDate? {
        let range = NSRange(raw.startIndex..., in: raw)
        guard let match = datePattern.firstMatch(in: raw, range: range), match.range == range else { return nil }

        func part(_ index: Int) -> String? {
            Range(match.range(at: index), in: raw).map { String(raw[$0]) }
        }
        guard let year = part(1).flatMap(Int.init), year > 0,
              let month = part(2).flatMap(Int.init), let day = part(3).flatMap(Int.init) else { return nil }
        let hour = part(4).flatMap(Int.init)
        let minute = part(5).flatMap(Int.init)
        let second = part(6).flatMap(Int.init) ?? 0
        let zone: TimeZone
        if let suffix = part(8) {
            if suffix == "Z" {
                zone = TimeZone(secondsFromGMT: 0)!
            } else {
                guard let hours = Int(suffix.dropFirst().prefix(2)), let minutes = Int(suffix.suffix(2)), minutes < 60,
                      let offset = TimeZone(secondsFromGMT: (hours * 60 + minutes) * (suffix.first == "-" ? -60 : 60)) else { return nil }
                zone = offset
            }
        } else {
            zone = timeZone
        }

        let clock = gregorian(zone)
        let fields = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        guard let base = clock.date(from: fields) else { return nil }
        let checked = clock.dateComponents([.year, .month, .day, .hour, .minute, .second], from: base)
        guard checked.year == year, checked.month == month, checked.day == day,
              checked.hour == (hour ?? 0), checked.minute == (minute ?? 0), checked.second == second else { return nil }
        let fraction = part(7).flatMap { Double("0." + $0) } ?? 0
        return ParsedDate(date: base.addingTimeInterval(fraction), dateOnly: hour == nil, zone: zone, components: fields)
    }

    private struct Arguments {
        let values: [String: Any]

        func string(_ key: String, allowEmpty: Bool = false) throws -> String? {
            guard let value = values[key], !(value is NSNull) else { return nil }
            guard let text = value as? String else { throw Failure("\(key) 应为字符串。") }
            if allowEmpty { return text }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { throw Failure("\(key) 不能为空。") }
            return trimmed
        }

        func requiredString(_ key: String) throws -> String {
            guard let value = try string(key) else { throw Failure("缺少 \(key)。") }
            return value
        }

        func timeZone() throws -> TimeZone {
            guard let identifier = try string("timezone") else { return .current }
            guard let zone = TimeZone(identifier: identifier) else { throw Failure("timezone 应为有效的时区名称，例如 Asia/Shanghai。") }
            return zone
        }

        func date(_ key: String, zone: TimeZone) throws -> ParsedDate? {
            guard let text = try string(key) else { return nil }
            guard let parsed = PiriAgenda.parseDate(text, timeZone: zone) else {
                throw Failure("\(key) 应为有效的 YYYY-MM-DD 或 ISO 8601 日期时间。")
            }
            return parsed
        }

        func integer(_ key: String, allowed: ClosedRange<Int>) throws -> Int? {
            guard let raw = values[key], !(raw is NSNull) else { return nil }
            guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
                  let integer = Int(exactly: value.doubleValue), allowed.contains(integer) else {
                throw Failure("\(key) 应为 \(allowed.lowerBound) 到 \(allowed.upperBound) 之间的整数。")
            }
            return integer
        }

        func bool(_ key: String) throws -> Bool? {
            guard let raw = values[key], !(raw is NSNull) else { return nil }
            guard let number = raw as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else {
                throw Failure("\(key) 应为布尔值。")
            }
            return number.boolValue
        }
    }

    private struct CalendarList {
        let start: Date
        let end: Date
        let calendar: String?
        let limit: Int

        init(_ args: Arguments, zone: TimeZone) throws {
            let clock = PiriAgenda.gregorian(zone)
            start = try args.date("start", zone: zone)?.date ?? clock.startOfDay(for: .now)
            end = try args.date("end", zone: zone)?.date ?? clock.date(byAdding: .day, value: 7, to: start) ?? start
            calendar = try args.string("calendar")
            limit = try args.integer("limit", allowed: 1...100) ?? 30
            guard end > start else { throw Failure("end 必须晚于 start。") }
            if let maximum = clock.date(byAdding: .year, value: 4, to: start), end > maximum {
                throw Failure("日历查询最长支持四年，请缩短起止日期范围。")
            }
        }
    }

    private struct EventChange {
        let id: String?
        let occurrence: Date?
        let title: String?
        let start: ParsedDate?
        let end: ParsedDate?
        let calendar: String?
        let notes: String?
        let allDay: Bool?
        let alert: Int?
        let eventZone: TimeZone?

        init(_ args: Arguments, creating: Bool, zone: TimeZone) throws {
            id = creating ? nil : try args.requiredString("id")
            let occurrenceDate = creating ? nil : try args.date("occurrence", zone: zone)
            if occurrenceDate?.dateOnly == true { throw Failure("请使用列表返回的完整 occurrence 日期时间。") }
            occurrence = occurrenceDate?.date
            title = creating ? try args.requiredString("title") : try args.string("title")
            start = try args.date("start", zone: zone)
            end = try args.date("end", zone: zone)
            calendar = try args.string("calendar")
            notes = try args.string("notes", allowEmpty: true)
            allDay = try args.bool("all_day")
            alert = try args.integer("alert_minutes_before", allowed: 0...10_080)
            eventZone = try args.string("timezone") == nil ? nil : zone

            if creating, start == nil { throw Failure("新建日程需要 start。") }
            if let start, let end, end.date <= start.date { throw Failure("end 必须晚于 start。") }
            if let expected = allDay ?? start?.dateOnly ?? end?.dateOnly,
               [start, end].compactMap({ $0 }).contains(where: { $0.dateOnly != expected }) {
                throw Failure("全天日程请使用 YYYY-MM-DD，定时日程请提供日期和时间。")
            }
            if !creating, title == nil, start == nil, end == nil, calendar == nil,
               notes == nil, allDay == nil, alert == nil, eventZone == nil {
                throw Failure("请指定需要修改的日程字段。")
            }
        }
    }

    private struct ReminderList {
        let list: String?
        let status: String
        let limit: Int

        init(_ args: Arguments) throws {
            list = try args.string("list")
            status = try args.string("status") ?? "pending"
            limit = try args.integer("limit", allowed: 1...100) ?? 30
            guard ["pending", "completed", "all"].contains(status) else {
                throw Failure("status 应为 pending、completed 或 all。")
            }
        }
    }

    private struct ReminderDraft {
        let title: String
        let due: ParsedDate?
        let list: String?
        let notes: String?
        let alert: Int?
        let frequency: EKRecurrenceFrequency?
        let explicitZone: TimeZone?
        let location: ReminderLocation?

        init(_ args: Arguments, zone: TimeZone) throws {
            title = try args.requiredString("title")
            due = try args.date("due", zone: zone)
            list = try args.string("list")
            notes = try args.string("notes", allowEmpty: true)
            alert = try args.integer("alert_minutes_before", allowed: 0...10_080)
            explicitZone = try args.string("timezone") == nil ? nil : zone
            location = try ReminderLocation(args)

            switch try args.string("repeat") {
            case nil: frequency = nil
            case "daily": frequency = .daily
            case "weekly": frequency = .weekly
            default: throw Failure("repeat 应为 daily 或 weekly。")
            }
            if location != nil, due != nil || frequency != nil || alert != nil {
                throw Failure("地点触发与定时提醒需要分别设置。")
            }
            if frequency != nil, due == nil { throw Failure("重复提醒事项需要首个 due 日期。") }
            if alert != nil, due?.dateOnly != false { throw Failure("提前提醒需要包含时间的 due。") }
        }
    }

    private struct ReminderLocation {
        enum Direction: String {
            case enter, leave

            init?(_ proximity: EKAlarmProximity) {
                switch proximity {
                case .enter: self = .enter
                case .leave: self = .leave
                default: return nil
                }
            }

            var proximity: EKAlarmProximity { self == .enter ? .enter : .leave }
            var label: String { self == .enter ? "到达 " : "离开 " }
        }

        let address: String
        let direction: Direction

        init?(_ args: Arguments) throws {
            let address = try args.string("location")
            let trigger = try args.string("proximity")
            if address == nil, trigger == nil { return nil }
            guard let address, address.count <= 250, !address.utf8.contains(0),
                  address.contains(where: \.isNumber) else {
                throw Failure("请提供带门牌号和城市的完整地址。")
            }
            guard let trigger, let direction = Direction(rawValue: trigger) else {
                throw Failure("请指定到达（enter）或离开（leave）时提醒。")
            }
            self.address = address
            self.direction = direction
        }

        @MainActor func alarm(valid: () -> Bool) async throws -> EKAlarm {
            try PiriAgenda.checkpoint(valid)
            guard #available(macOS 26, *) else {
                let geocoder = CLGeocoder()
                let results = try await geocoder.geocodeAddressString(address)
                try PiriAgenda.checkpoint(valid)
                guard results.count == 1, let match = results.first,
                      let point = match.location, let number = match.subThoroughfare, !number.isEmpty else {
                    throw Failure("请补充能核实的门牌号和城市。")
                }
                let target = EKStructuredLocation(title: address)
                target.geoLocation = point
                let alarm = EKAlarm()
                alarm.structuredLocation = target
                alarm.proximity = direction.proximity
                return alarm
            }
            guard let request = MKGeocodingRequest(addressString: address) else {
                throw Failure("Apple 地图无法识别这个地址。")
            }
            let results = try await withTaskCancellationHandler {
                try await request.mapItems
            } onCancel: {
                request.cancel()
            }
            try PiriAgenda.checkpoint(valid)
            guard results.count == 1, let result = results.first else {
                throw Failure(results.isEmpty ? "Apple 地图没有找到这个地址。" : "Apple 地图找到多个地点。请补充城市或地区等具体地址。")
            }
            return try alarm(for: result)
        }

        @available(macOS 26, *)
        func alarm(for result: MKMapItem) throws -> EKAlarm {
            guard !result.isCurrentLocation, CLLocationCoordinate2DIsValid(result.location.coordinate),
                  let resolved = result.address, let street = resolved.shortAddress,
                  street.contains(where: \.isNumber), !resolved.fullAddress.isEmpty else {
                throw Failure("Apple 地图没有查到这个地点的具体门牌地址。")
            }
            let location = EKStructuredLocation(title: resolved.fullAddress.replacingOccurrences(of: "\n", with: ", "))
            location.geoLocation = result.location
            let alarm = EKAlarm()
            alarm.structuredLocation = location
            alarm.proximity = direction.proximity
            return alarm
        }
    }

    /// Tests native alarm construction and mutually exclusive triggers without saving a personal reminder.
    @available(macOS 26, *)
    static func locationSelfTest() throws {
        let arguments = Arguments(values: ["location": "1 Example Street, Example City", "proximity": "leave"])
        let position = CLLocation(latitude: 31.2, longitude: 121.4)
        guard let address = MKAddress(fullAddress: "1 Example Street, Example City", shortAddress: "1 Example Street"),
              let reminder = try ReminderLocation(arguments) else {
            throw Failure("地点提醒自检无法构造地址。")
        }
        let alarm = try reminder.alarm(for: MKMapItem(location: position, address: address))
        let mixedTrigger = Arguments(values: ["title": "示例", "location": reminder.address,
                                              "proximity": "enter", "due": "2026-12-10T10:00:00+08:00"])
        guard alarm.proximity == .leave, alarm.absoluteDate == nil,
              alarm.structuredLocation?.geoLocation?.distance(from: position) == 0,
              (try? ReminderDraft(mixedTrigger, zone: .current)) == nil else {
            throw Failure("地点提醒自检无法确认触发条件。")
        }
    }
}

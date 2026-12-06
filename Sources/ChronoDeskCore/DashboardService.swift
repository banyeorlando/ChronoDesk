import Foundation

public final class DashboardService: @unchecked Sendable {
    private let store: EventStoreProtocol
    public let calendar: LocalDayCalendar
    private let calculator: WorkTimeCalculator

    public init(store: EventStoreProtocol, calendar: LocalDayCalendar = LocalDayCalendar()) {
        self.store = store
        self.calendar = calendar
        self.calculator = WorkTimeCalculator(calendar: calendar)
    }

    public func range(from: String, through: String, now: Date = Date()) throws -> [DayStats] {
        let start = try calendar.date(from: from)
        let endWindow = try calendar.dayInterval(for: through)
        let events = try store.events(from: start, through: min(endWindow.end, now))
        let overrides = try store.overrides(from: from, through: through)
        let suppressedDates = try store.suppressedDays(from: from, through: through)
        return try calculator.range(
            events: events,
            from: from,
            through: through,
            now: now,
            overrides: overrides,
            suppressedDates: suppressedDates
        ).map { day in
            guard try calendar.isWeekend(day.date) else { return day }
            let confirmed = try store.metadata(WorkConfirmation.metadataKey(for: day.date)) == "true"
            return DayStats(date: day.date, workDuration: confirmed ? day.workDuration : 0,
                            firstUnlock: confirmed ? day.firstUnlock : nil, lastLock: confirmed ? day.lastLock : nil,
                            ongoing: confirmed && day.ongoing, edited: confirmed && day.edited, deleted: day.deleted,
                            overrideStart: confirmed ? day.overrideStart : nil, overrideEnd: confirmed ? day.overrideEnd : nil,
                            workConfirmation: confirmed ? .confirmed : .required)
        }
    }

    public func today(now: Date = Date()) throws -> DayStats {
        let date = calendar.dateString(now)
        return try range(from: date, through: date, now: now)[0]
    }

    public func confirmWork(_ date: String, start: Date? = nil, end: Date? = nil, now: Date = Date()) throws {
        guard try calendar.isWeekend(date) else { throw ChronoDeskError.invalidDateRange }
        guard try !recordState(for: date).suppressed else { throw ChronoDeskError.invalidOverride }
        if start == nil && end == nil, try store.metadata(WorkConfirmation.metadataKey(for: date)) == "true" { return }
        var fixed: DayOverride?
        if start != nil || end != nil {
            guard date <= calendar.dateString(now) else { throw ChronoDeskError.invalidDateRange }
            fixed = try validatedOverride(date, start: start, end: end, now: now)
        } else if date < calendar.dateString(now) {
            let day = try effectiveStats(for: date, now: now)
            if let start = day.firstUnlock, let end = day.lastLock, end > start {
                fixed = DayOverride(start: start, end: end)
            }
        }
        try store.setWorkConfirmation(date, confirmed: true, override: fixed)
    }

    public func cancelWorkConfirmation(_ date: String) throws {
        guard try calendar.isWeekend(date) else { throw ChronoDeskError.invalidDateRange }
        try store.setWorkConfirmation(date, confirmed: false, override: nil)
    }

    public func endWork(_ date: String, now: Date = Date()) throws {
        guard date == calendar.dateString(now), try calendar.isWeekend(date) else {
            throw ChronoDeskError.invalidDateRange
        }
        let day = try today(now: now)
        guard day.workConfirmation == .confirmed, !day.deleted,
              let start = day.firstUnlock, let last = day.lastLock, min(last, now) > start else {
            throw ChronoDeskError.invalidOverride
        }
        try store.setWorkConfirmation(date, confirmed: true, override: DayOverride(start: start, end: min(last, now)))
    }

    private func effectiveStats(for date: String, now: Date) throws -> DayStats {
        let window = try calendar.dayInterval(for: date)
        return try calculator.stats(events: store.events(from: window.start, through: min(window.end, now)),
                                    date: date, now: now, override: store.override(for: date))
    }

    public func automaticStats(for date: String, now: Date = Date()) throws -> DayStats {
        let window = try calendar.dayInterval(for: date)
        let events = try store.events(from: window.start, through: min(window.end, now))
        return try calculator.stats(events: events, date: date, now: now)
    }

    public func workConfirmationDraft(for date: String, now: Date = Date()) throws -> DayStats {
        guard try calendar.isWeekend(date), date < calendar.dateString(now),
              try !recordState(for: date).suppressed else { throw ChronoDeskError.invalidDateRange }
        return try effectiveStats(for: date, now: now)
    }

    public func recordState(for date: String) throws -> DayRecordState {
        _ = try calendar.date(from: date)
        return try DayRecordState(
            override: store.override(for: date),
            suppressed: store.suppressedDays(from: date, through: date).contains(date)
        )
    }

    public func restoreRecordState(_ date: String, state: DayRecordState) throws {
        _ = try calendar.date(from: date)
        try store.restoreDayState(date, override: state.override, suppressed: state.suppressed)
    }

    public func weekAverage(
        containing anchor: Date,
        now: Date = Date(),
        includeToday: Bool
    ) throws -> WeekAverage {
        let week = calendar.weekRange(containing: anchor)
        let stats = try range(from: week.from, through: week.to, now: now)
        return calculator.weekAverage(stats: stats, today: calendar.dateString(now), includeToday: includeToday)
    }

    public func setOverride(_ date: String, start: Date?, end: Date?, now: Date = Date()) throws {
        try store.setOverrideAndRestoreDay(date, override: validatedOverride(date, start: start, end: end, now: now))
    }

    private func validatedOverride(_ date: String, start: Date?, end: Date?, now: Date) throws -> DayOverride {
        let window = try calendar.dayInterval(for: date)
        if let start, start < window.start || start >= window.end { throw ChronoDeskError.invalidOverride }
        if let end, end < window.start || end >= window.end { throw ChronoDeskError.invalidOverride }
        if let start, let end, end <= start { throw ChronoDeskError.invalidOverride }
        let override = DayOverride(start: start, end: end)
        if (start == nil) != (end == nil) {
            let events = try store.events(from: window.start, through: min(window.end, now))
            let effective = try calculator.stats(events: events, date: date, now: now, override: override)
            if let first = effective.firstUnlock, let last = effective.lastLock, last <= first {
                throw ChronoDeskError.invalidOverride
            }
        }
        return override
    }

    public func clearOverride(_ date: String) throws {
        try store.setOverride(date, override: nil)
    }

    public func deleteRecord(_ date: String, now: Date = Date()) throws {
        let day = try calendar.date(from: date)
        guard day <= calendar.calendar.startOfDay(for: now) else {
            throw ChronoDeskError.invalidDateRange
        }
        try store.suppressDayAndClearOverride(date)
    }

    public func restoreAutomaticStats(_ date: String) throws {
        _ = try calendar.date(from: date)
        try store.restoreAutomaticStats(date)
    }
}

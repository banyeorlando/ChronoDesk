import Foundation

public struct WorkTimeCalculator: Sendable {
    private struct Interval {
        let start: Date
        let end: Date
        let openEnd: Bool
    }

    public let calendar: LocalDayCalendar

    public init(calendar: LocalDayCalendar = LocalDayCalendar()) {
        self.calendar = calendar
    }

    public func stats(
        events: [WorkEvent],
        date: String,
        now: Date,
        override: DayOverride? = nil,
        suppressed: Bool = false
    ) throws -> DayStats {
        try stats(
            intervals: intervals(events: events, now: now),
            date: date,
            override: override,
            suppressed: suppressed
        )
    }

    private func stats(
        intervals: [Interval],
        date: String,
        override: DayOverride?,
        suppressed: Bool
    ) throws -> DayStats {
        let window = try calendar.dayInterval(for: date)
        if suppressed {
            return DayStats(date: date, workDuration: 0, deleted: true)
        }
        let overlapping = intervals.filter {
            $0.end > window.start && $0.start < window.end
        }

        var firstUnlock = overlapping.map(\.start).min().map { max($0, window.start) }
        var lastLock = overlapping.map(\.end).max().map { min($0, window.end) }
        var ongoing = overlapping.contains { $0.openEnd && $0.end < window.end }

        let edited = override?.start != nil || override?.end != nil
        if let start = override?.start { firstUnlock = start }
        if let end = override?.end {
            lastLock = end
            ongoing = false
        }

        let duration: TimeInterval
        if let firstUnlock, let lastLock {
            duration = max(0, lastLock.timeIntervalSince(firstUnlock))
        } else {
            duration = 0
        }

        return DayStats(
            date: date,
            workDuration: duration,
            firstUnlock: firstUnlock,
            lastLock: lastLock,
            ongoing: ongoing,
            edited: edited,
            overrideStart: override?.start,
            overrideEnd: override?.end
        )
    }

    public func range(
        events: [WorkEvent],
        from: String,
        through: String,
        now: Date,
        overrides: [String: DayOverride] = [:],
        suppressedDates: Set<String> = []
    ) throws -> [DayStats] {
        let dates = try calendar.dateStrings(from: from, through: through)
        let intervals = intervals(events: events, now: now)
        return try dates.map {
            try stats(
                intervals: intervals,
                date: $0,
                override: overrides[$0],
                suppressed: suppressedDates.contains($0)
            )
        }
    }

    public func weekAverage(
        stats: [DayStats],
        today: String,
        includeToday: Bool
    ) -> WeekAverage {
        let summary = PeriodSummary(stats: stats, today: today, includeToday: includeToday)
        return WeekAverage(averageDuration: summary.averageDuration, days: summary.days, includesToday: summary.includesToday)
    }

    private func intervals(events: [WorkEvent], now: Date) -> [Interval] {
        // Database sequence preserves state transitions when the wall clock moves
        // backwards. Callers supplying plain events retain timestamp ordering.
        let hasSequence = events.allSatisfy { $0.sequence != nil }
        let sorted = events.sorted {
            hasSequence ? $0.sequence! < $1.sequence! : $0.timestamp < $1.timestamp
        }
        var output: [Interval] = []
        var openStart: Date?

        for event in sorted {
            if !hasSequence && event.timestamp > now { continue }
            switch event.kind {
            case .unlock:
                guard event.timestamp <= now else { continue }
                if openStart == nil || event.timestamp < openStart! {
                    openStart = event.timestamp
                }
            case .lock:
                if let start = openStart {
                    if event.timestamp > start && event.timestamp <= now {
                        output.append(Interval(start: start, end: event.timestamp, openEnd: false))
                    }
                    openStart = nil
                }
            }
        }
        if let start = openStart, now > start {
            output.append(Interval(start: start, end: now, openEnd: true))
        }
        return output
    }
}

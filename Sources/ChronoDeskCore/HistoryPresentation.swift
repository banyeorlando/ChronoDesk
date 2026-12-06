import Foundation

public struct DateRange: Equatable, Sendable {
    public let from: String
    public let through: String

    public init(from: String, through: String) {
        self.from = from
        self.through = through
    }
}

public struct HistorySelection: Sendable {
    public enum Mode: Int, CaseIterable, Sendable {
        // Raw values are the identifiers already stored in history.mode.
        case week = 1
        case month = 2
        case sevenDays = 4
        case thirtyDays = 3
        case customRange = 5
    }

    public var mode: Mode
    public var monthlyBasis: MonthlyBasis
    public private(set) var anchor: Date
    public private(set) var rangeStart: Date
    public let calendar: LocalDayCalendar

    public init(
        mode: Mode = .week,
        anchor: Date = Date(),
        calendar: LocalDayCalendar = LocalDayCalendar(),
        monthlyBasis: MonthlyBasis = .calendarMonth
    ) {
        self.mode = mode
        self.anchor = anchor
        self.rangeStart = calendar.calendar.startOfDay(for: anchor)
        self.calendar = calendar
        self.monthlyBasis = monthlyBasis
    }

    public var range: DateRange {
        switch mode {
        case .week:
            let week = calendar.weekRange(containing: anchor)
            return DateRange(from: week.from, through: week.to)
        case .month:
            let month = calendar.monthlyRange(containing: anchor, basis: monthlyBasis)
            return DateRange(from: month.from, through: month.to)
        case .sevenDays, .thirtyDays:
            let days = mode == .sevenDays ? 7 : 30
            return DateRange(
                from: calendar.dateString(calendar.addingDays(1 - days, to: anchor)),
                through: calendar.dateString(anchor)
            )
        case .customRange:
            return DateRange(from: calendar.dateString(rangeStart), through: calendar.dateString(anchor))
        }
    }

    public func currentAnchor(now: Date, includeToday _: Bool = true) -> Date {
        mode == .month ? calendar.currentMonthlyAnchor(now: now, basis: monthlyBasis) : now
    }

    public mutating func setCustomRange(from start: Date, through end: Date) throws {
        let start = calendar.calendar.startOfDay(for: start)
        let end = calendar.calendar.startOfDay(for: end)
        guard start <= end else { throw ChronoDeskError.invalidDateRange }
        mode = .customRange
        rangeStart = start
        anchor = end
    }

    public mutating func move(by periods: Int) {
        if mode == .month {
            anchor = calendar.addingMonths(periods, to: anchor)
            return
        }
        if mode == .customRange {
            let days = calendar.calendar.dateComponents([.day], from: rangeStart, to: anchor).day! + 1
            rangeStart = calendar.addingDays(days * periods, to: rangeStart)
            anchor = calendar.addingDays(days * periods, to: anchor)
            return
        }
        let days = mode == .thirtyDays ? 30 : 7
        anchor = calendar.addingDays(days * periods, to: anchor)
    }

    public mutating func reset(to date: Date = Date()) {
        if mode == .customRange {
            let days = calendar.calendar.dateComponents([.day], from: calendar.calendar.startOfDay(for: anchor),
                                                        to: calendar.calendar.startOfDay(for: date)).day!
            rangeStart = calendar.addingDays(days, to: rangeStart)
        }
        anchor = date
    }
}

public enum DurationText {
    public static func string(_ duration: TimeInterval) -> String {
        let totalMinutes = max(0, Int(duration / 60))
        return "\(totalMinutes / 60)h \(String(format: "%02d", totalMinutes % 60))m"
    }
}

public struct ManualEditDefaults: Sendable {
    public let start: Date
    public let end: Date

    public init(stats: DayStats, calendar: LocalDayCalendar) throws {
        let day = try calendar.date(from: stats.date)
        self.start = stats.firstUnlock ?? day.addingTimeInterval(9 * 3_600)
        self.end = stats.lastLock ?? day.addingTimeInterval(18 * 3_600)
    }
}
